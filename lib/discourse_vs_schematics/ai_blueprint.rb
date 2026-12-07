# frozen_string_literal: true

require "digest"
require "zip"

module ::DiscourseVsSchematics
  class AiBlueprint
    class Invalid < StandardError
      attr_reader :details

      def initialize(message, reason: "format", **context)
        super(message)
        @details = { reason: reason, **context }
      end

      def at_operation(index)
        self.class.new("operations[#{index}]: #{message}", **details, operation: index + 1)
      end
    end

    MAX_OPERATIONS = 256
    MAX_EDGE = 64
    MAX_BLOCKS = 32_768
    MAX_WORK = 262_144
    FACES = %w[north east south west up down].freeze
    PREVIEW_FIELDS = %w[
      code
      material
      draw
      shape
      rotation
      boxes
      textures
      textureRotations
      fluid
    ].freeze

    attr_reader :plan, :schematic, :dimensions

    def initialize(plan, catalog)
      @catalog = catalog
      @plan = plan
      check(plan.is_a?(Hash) && (plan.keys - %w[name reply operations]).empty?, "Use only name, reply and operations.")
      %w[name reply]
        .zip([100, 1600])
        .each do |key, limit|
          value = plan[key]
          check(value.is_a?(String) && value.valid_encoding? && value.strip.size.between?(1, limit) && !value.include?("\0"),
                "#{key} must be text of 1 to #{limit} characters.", reason: "text", field: key, limit: limit)
        end
      operations = plan["operations"]
      check(operations.is_a?(Array) && operations.size.between?(1, MAX_OPERATIONS),
            "Use 1 to #{MAX_OPERATIONS} operations. Combine adjacent fills.", reason: "operations", limit: MAX_OPERATIONS)
      @solid = {}
      @fluid = {}
      @entities = {}
      @decors = {}
      @palette = {}
      @carvings = []
      @work = 0
      operations.each_with_index do |op, index|
        apply(op)
      rescue Invalid => e
        raise e.at_operation(index)
      end
      assemble
    end

    def preview
      {
        dimensions: dimensions,
        indices: schematic["Indices"],
        blockIds: schematic["BlockIds"],
        palette: @palette.transform_values { |row| row.slice(*PREVIEW_FIELDS) },
        chisels: @carvings,
        decorIndices: schematic["DecorIndices"],
        decorIds: schematic["DecorIds"]
      }
    end

    def archive(author)
      json = JSON.generate(schematic)
      manifest = {
        formatVersion: 1,
        name: plan["name"],
        author: author,
        description: plan["reply"],
        gameVersion: @catalog.version,
        dimensions: dimensions,
        anchorOffset: {
          x: 0,
          y: 0,
          z: 0
        },
        blockCount: schematic["Indices"].size,
        materialCount: @palette.size,
        dependencies: [],
        capabilities: [],
        schematicSha256: Digest::SHA256.hexdigest(json)
      }
      entries = { "schematic.json" => json }
      unless @entities.empty?
        manifest[:capabilities] << "blockentities"
        records =
          @entities.map do |index, entity|
            {
              position: position(index),
              class: @solid.fetch(index)["entity"],
              treeAscii85: entity[:payload]
            }
          end
        entries["blockentities.json"] = JSON.generate(records)
      end
      unless @carvings.empty?
        manifest[:capabilities] << "chisel-voxels"
        entries["chisel.json"] = JSON.generate(@carvings)
      end
      entries["manifest.json"] = JSON.generate(manifest)
      Zip::OutputStream
        .write_buffer do |zip|
          entries.each do |name, bytes|
            zip.put_next_entry(name)
            zip.write(bytes)
          end
        end
        .string
    end

    private

    def check(condition, message, reason: "format", **context)
      raise Invalid.new(message, reason: reason, **context) unless condition
    end

    def point?(value, edge)
      value.is_a?(Array) && value.size == 3 &&
        value.all? { |n| n.is_a?(Integer) && n.between?(0, edge - 1) }
    end

    def bounds(op, edge)
      a = op["from"]
      b = op.fetch("to", a)
      check(point?(a, edge) && point?(b, edge) && a.zip(b).all? { |low, high| low <= high },
            "Use integer [x,y,z] corners from 0 to #{edge - 1}, from <= to on each axis.",
            reason: "coordinates", limit: edge - 1)
      [a, b]
    end

    def position(index)
      { x: index & 1023, y: index >> 20, z: (index >> 10) & 1023 }
    end

    def collectible(kind, code)
      row = @catalog.find(kind, code)
      return row if row
      unless GameCatalog.code?(code)
        raise Invalid.new("Supply a namespaced catalog code for #{kind}.", reason: "material")
      end
      raise Invalid.new("Unknown #{kind} code #{code}. Use an exact catalog code.",
                        reason: "unknown_#{kind}", code: code)
    end

    def apply(op)
      check(op.is_a?(Hash) && (op.keys - %w[block from to contents voxels face]).empty?,
            "Each operation takes block, from, and optional to, contents, voxels or face.")
      low, high = bounds(op, MAX_EDGE)
      @work += low.zip(high).map { |a, b| b - a + 1 }.reduce(:*)
      check(@work <= MAX_WORK, "Reduce overlapping fills to at most #{MAX_WORK} visited cells.",
            reason: "work", limit: MAX_WORK)
      row = collectible("block", op["block"]) unless op["block"] == "game:air"
      face = FACES.index(op["face"])
      if row&.fetch("behaviors", [])&.include?("Decor")
        check(face, "A Decor block needs a face on a supporting solid block.", reason: "decor_face")
      else
        check(!op.key?("face"), "Only Decor blocks take a face.", reason: "decor_face")
      end
      special = op.key?("contents") || op.key?("voxels")
      check(!special || (row && low == high), "Use contents or voxels on one block.", reason: "single_block")
      check(!op.key?("voxels") || row["code"] == "game:chiseledblock",
            "Only game:chiseledblock takes voxels.", reason: "voxels")
      check(row&.dig("code") != "game:chiseledblock" || op.key?("voxels"),
            "game:chiseledblock requires voxels.", reason: "voxels")
      entity =
        if op.key?("contents")
          check(!op.key?("voxels") && /\Agame:chest-(north|south|west|east)\z/.match?(row["code"]),
                "Only a single directional chest takes contents.", reason: "contents")
          chest(row, op["contents"])
        elsif op.key?("voxels")
          carve(row, op["voxels"])
        end
      (low[1]..high[1]).each do |y|
        (low[2]..high[2]).each do |z|
          (low[0]..high[0]).each do |x|
            index = (y << 20) | (z << 10) | x
            if row.nil?
              @solid.delete(index)
              @fluid.delete(index)
              @entities.delete(index)
              @decors.delete(index)
            elsif face
              (@decors[index] ||= {})[face] = row
            elsif row["fluid"]
              @fluid[index] = row
            else
              @solid[index] = row
              entity ? @entities[index] = entity : @entities.delete(index)
            end
          end
        end
      end
    end

    def chest(row, contents)
      check(contents.is_a?(Array) && contents.size.between?(1, 16), "Use 1 to 16 chest slots.", reason: "contents")
      inventory =
        contents.map do |slot|
          check(slot.is_a?(Hash), "Each chest slot needs a block or item code.", reason: "contents")
          kind = slot.key?("item") ? "item" : "block"
          check((slot.keys - [kind, "count"]).empty?, "Use one block or item and an optional count per slot.",
                reason: "contents")
          object = collectible(kind, slot[kind])
          count = slot.fetch("count", 1)
          limit = object.fetch("stack")
          check(count.is_a?(Integer) && count.between?(1, limit), "Use a stack count from 1 to #{limit}.",
                reason: "stack", limit: limit)
          [object, count]
        end
      stacks = inventory.map { |object, count| [object["kind"], object["id"], count] }
      { palette: inventory.map(&:first), payload: SchematicTree.chest(row["code"], stacks) }
    end

    def carve(row, voxels)
      check(voxels.is_a?(Array) && voxels.size.between?(1, 64), "Use 1 to 64 voxel cuboids.", reason: "voxels")
      materials = []
      cuboids =
        voxels.map do |voxel|
          check(voxel.is_a?(Hash) && (voxel.keys - %w[block from to]).empty?,
                "Each voxel cuboid takes block, from and optional to.", reason: "voxels")
          material = collectible("block", voxel["block"])
          check(!material["fluid"] && material["code"] != row["code"],
                "Use a solid, non-chiseled voxel material.", reason: "voxels")
          index = materials.index(material)
          unless index
            index = materials.size
            materials << material
          end
          (x, y, z), (ex, ey, ez) = bounds(voxel, 16)
          x | (y << 4) | (z << 8) | (ex << 12) | (ey << 16) | (ez << 20) | (index << 24)
        end
      ids = materials.map { |m| m["id"] }
      {
        palette: materials,
        payload: SchematicTree.chisel(row["code"], ids, cuboids),
        carving: {
          blockIds: ids,
          voxelCuboids: cuboids,
          originalVoxelCuboids: cuboids
        }
      }
    end

    def assemble
      check((@solid.size + @fluid.size).between?(1, MAX_BLOCKS), "Place 1 to #{MAX_BLOCKS} blocks.",
            reason: "blocks", limit: MAX_BLOCKS)
      indices = []
      ids = []
      max_x = max_y = max_z = 0
      (@solid.keys | @fluid.keys).sort.each do |index|
        max_x = [max_x, index & 1023].max
        max_y = [max_y, index >> 20].max
        max_z = [max_z, (index >> 10) & 1023].max
        [@solid[index], @fluid[index]].compact.each do |row|
          indices << index
          ids << row["id"]
          @palette[row["id"]] = row
        end
      end
      @dimensions = { x: max_x + 1, y: max_y + 1, z: max_z + 1 }
      items = {}
      decor_indices = []
      decor_ids = []
      @decors.each do |index, faces|
        point = position(index).values.join(", ")
        check(@solid.key?(index), "A decoration at [#{point}] needs a solid support.", reason: "support", point: point)
        faces.each do |face, row|
          @palette[row["id"]] = row
          decor_indices << index
          decor_ids << ((face << 24) | row["id"])
        end
      end
      check(indices.size + decor_ids.size <= MAX_BLOCKS, "Include decorations in the #{MAX_BLOCKS} block limit.",
            reason: "blocks", limit: MAX_BLOCKS)
      @entities.each do |index, entity|
        entity[:palette].each do |row|
          if row["kind"] == "item"
            items[row["id"]] = row["code"]
          else
            @palette[row["id"]] = row
          end
        end
        @carvings << entity[:carving].merge(position: position(index)) if entity[:carving]
      end
      check(@palette.size <= 128, "Use at most 128 distinct block codes.", reason: "palette", limit: 128)
      @schematic = {
        "GameVersion" => @catalog.version,
        "SizeX" => dimensions[:x],
        "SizeY" => dimensions[:y],
        "SizeZ" => dimensions[:z],
        "BlockCodes" => @palette.transform_values { |r| r["code"] },
        "ItemCodes" => items,
        "Indices" => indices,
        "BlockIds" => ids,
        "BlockEntities" => @entities.transform_values { |e| e[:payload] },
        "Entities" => [],
        "DecorIndices" => decor_indices,
        "DecorIds" => decor_ids
      }
    end
  end
end
