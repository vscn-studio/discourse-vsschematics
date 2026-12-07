# frozen_string_literal: true

module ::DiscourseVsSchematics
  class AiDesigner
    DETAIL_LEVELS = {
      "simple" => "Keep the requested dimensions and function. Use a few large cuboid fills and simplify small details.",
      "balanced" => "Define a recognizable silhouette, structural frame, entrances and a usable interior.",
      "detailed" => "Add depth to the facade, vary the roofline and furnish spaces for their purpose. Use repeated cuboids for trim, beams and recessed windows."
    }.freeze

    INSTRUCTIONS = <<~TEXT.freeze
      Design buildable Vintage Story blueprints. Reply in the builder's language. Output one compact JSON object, without prose or Markdown.
      The forum creates the downloadable .vsbp from your operations.
      The catalog is for the selected game version. Use exact namespaced codes from its rows.
      To find additional blocks, items, orientations or traits, first return {"lookup":[{"q":"oak stairs","kind":"block"},{"q":"stick","kind":"item"}]}.
      Prefer the supplied palette. Only request a lookup for missing materials, up to 8 short English or Chinese queries per round.
      lookup_rounds_left gives the remaining budget. With zero left, finish using known codes.
      On a correction, use the exact codes in material_suggestions or the supplied catalog. Check every occurrence.
      For a finished design write name (1 to 100 characters), a short reply (1 to 1600 characters),
      then the operations array last. Example: {"name":"Oak platform","reply":"An oak floor.","operations":[["game:planks-oak-ns",0,0,0,4,0,4]]}.
      For a revision, you may return "append_operations" instead of "operations" to overlay changes on the previous plan.
      Otherwise return the complete design. Preserve previous work unless asked to change it.
      Use [block,x,y,z] for one block or [block,x1,y1,z1,x2,y2,z2] for an inclusive cuboid.
      Combine adjacent fills. For contents, voxels or face use an object with block, from and optional to.
      Coordinates are [x,y,z], y points up, 0..63 per axis. Later fills overwrite
      earlier ones. Use game:air to carve rooms, windows or openings. Fluids have their own layer.
      For a catalog block with Decor behavior, set "face" to north/east/south/west/up/down.
      Its coordinates refer to the supporting solid block. Place the support in the design too.
      Follow requested dimensions and orientation (north is -z, east is +x). For inhabited buildings, lay the foundation,
      enclose walls, carve a connected interior and two-block-high doorways, then add roof, windows and fixtures.
      Check that later fills keep entrances open and stairs connect floors. Scale detail to the request.
      Use at most 256 operations, 32768 placed blocks,
      128 different block codes and 262144 visited cells across all operations.
      For a stocked single chest, use game:chest-north, game:chest-south, game:chest-east or game:chest-west and add
      "contents":[{"item":"game:stick","count":3}]. A stack may use "block" instead of "item".
      Allow 16 stacks per chest and respect catalog stack limits. Standalone items go in chests.
      For a single game:chiseledblock, include "voxels":[{"block":"game:cobblestone-granite","from":[0,0,0],"to":[15,7,15]}].
      Voxel cuboids use the object form and inclusive local 0..15 coordinates, up to 64 per chiseled block.
      Use the exact version's registered variants for stairs, slabs, roofing, light sources and other special blocks.
    TEXT

    def self.generate(
      catalog, provider, prompt, parent,
      detail_level: "balanced", lookup_rounds: 1, repair_attempts: 1
    )
      palette = (catalog.starters + catalog.search(prompt)).uniq { |r| [r["kind"], r["code"]] }
      input = {
        version: catalog.version,
        request: prompt,
        detail: DETAIL_LEVELS.fetch(detail_level),
        lookup_rounds_left: lookup_rounds,
        previous: parent&.plan,
        conversation: parent&.conversation(limit: 4),
        catalog: palette.map { |r| r.slice(*GameCatalog::PALETTE_FIELDS) }
      }
      messages = [{ type: :user, content: JSON.generate(input) }]
      response = AiDesignResponse.new
      phase = "running"
      loop do
        yield phase if block_given?
        limited = false
        begin
          raw = provider.complete(INSTRUCTIONS, messages) do
            yield "receiving" if phase == "running" && block_given?
          end
        rescue AiProvider::OutputLimit => e
          limited = true
          raw = e.content
        end
        materials = []
        output = nil
        begin
          output = response.parse(raw, limited: limited)
          unless output.is_a?(Hash) && output.key?("lookup")
            materials = normalize_operations(output)
            return AiBlueprint.new(expand_revision(output, parent), catalog)
          end
          if lookup_rounds.zero?
            raise AiBlueprint::Invalid.new("No lookups left. Finish with the supplied palette.", reason: "lookup")
          end
          results = lookup(catalog, output["lookup"])
          lookup_rounds -= 1
          feedback = { results: results, lookup_rounds_left: lookup_rounds }
          phase = "using_materials"
        rescue AiBlueprint::Invalid => e
          raise if repair_attempts.zero?
          repair_attempts -= 1
          phase = "repairing"
          feedback = { correct_design: e.message, lookup_rounds_left: lookup_rounds }
          if (prefix = response.partial)
            phase = "continuing"
            output = prefix
            feedback[:completed_operations] = (prefix["operations"] || prefix.fetch("append_operations")).size
            feedback[:correct_design] +=
              ' Return {"remaining_operations":[...]} with only the missing fills, starting with the interrupted one.' \
              " Return an empty list only if the design is finished. You may also return a complete replacement design."
          else
            suggestions = material_suggestions(catalog, materials)
            feedback[:material_suggestions] = suggestions unless suggestions.empty?
          end
        end
        prior = output.nil? ? raw : JSON.generate(output)
        messages << { type: :model, content: excerpt(prior) } << { type: :user, content: JSON.generate(feedback) }
      end
    end

    def self.excerpt(raw)
      return "" unless raw.is_a?(String)
      if raw.bytesize <= 48_000
        text = raw.dup.force_encoding("UTF-8").scrub
        return text if text.size <= 12_000
      end
      window = [raw.bytesize, 24_000].min
      head = raw.byteslice(0, window).force_encoding("UTF-8").scrub
      tail = raw.byteslice(-window, window).force_encoding("UTF-8").scrub
      "#{head[0, 6_000]}\n…\n#{tail[-6_000, 6_000]}"
    end

    # Normalize only freshly parsed model output, before merging a revision with its parent.
    def self.normalize_operations(output)
      return [] unless output.is_a?(Hash)
      operations = output["append_operations"] || output["operations"]
      return [] unless operations.is_a?(Array) && operations.size <= AiBlueprint::MAX_OPERATIONS
      materials = []
      operations.each_with_index do |op, index|
        if op.is_a?(Array) && [4, 7].include?(op.size)
          fill = { "block" => op[0], "from" => op[1, 3] }
          fill["to"] = op[4, 3] if op.size == 7
          op = operations[index] = fill
        end
        next unless op.is_a?(Hash)
        normalize_fill(op, materials)
        if op["voxels"].is_a?(Array)
          op["voxels"].each { |voxel| normalize_fill(voxel, materials) if voxel.is_a?(Hash) }
        end
        if op["contents"].is_a?(Array)
          op["contents"].each do |slot|
            next unless slot.is_a?(Hash)
            normalize_code(slot, slot.key?("item") ? "item" : "block", materials)
          end
        end
      end
      materials.uniq
    end

    def self.normalize_fill(fill, materials)
      normalize_code(fill, "block", materials)
      corners = fill.values_at("from", "to")
      return unless corners.all? { |p| p.is_a?(Array) && p.size == 3 && p.all?(Integer) }
      fill["from"], fill["to"] = corners.transpose.map(&:minmax).transpose
    end

    def self.normalize_code(entry, kind, materials)
      code = entry[kind]
      return unless code.is_a?(String) && code.ascii_only? && code.bytesize <= 128
      code = code.strip.downcase
      code = "game:#{code}" unless code.include?(":")
      return unless GameCatalog.code?(code)
      entry[kind] = code
      materials << [kind, code]
    end

    def self.material_suggestions(catalog, materials)
      missing = materials.reject { |kind, code| code == "game:air" || catalog.find(kind, code) }
      missing.first(8).map do |kind, code|
        candidates = catalog.search(code, kind, limit: 4).map { |row| row.fetch("code") }
        { kind: kind, unknown: code, candidates: candidates }
      end
    end

    def self.expand_revision(output, parent)
      return output unless output.is_a?(Hash) && output.key?("append_operations")
      additions = output["append_operations"]
      unless parent && !output.key?("operations") && additions.is_a?(Array) && additions.any?
        raise AiBlueprint::Invalid.new(
          "Use append_operations only for additions to a previous design, or return the complete operations array.",
          reason: "revision"
        )
      end
      output.except("append_operations").merge("operations" => parent.plan.fetch("operations") + additions)
    end

    def self.lookup(catalog, queries)
      unless queries.is_a?(Array) && queries.size.between?(1, 8)
        raise AiBlueprint::Invalid.new("Use 1 to 8 lookup queries.", reason: "lookup")
      end
      queries.map do |q|
        unless q.is_a?(Hash) && q["q"].is_a?(String) && q["q"].strip.size.between?(1, 120) &&
                 [nil, "block", "item"].include?(q["kind"])
          raise AiBlueprint::Invalid.new("Each lookup needs a short q string and an optional block or item kind.", reason: "lookup")
        end
        { q: q["q"], matches: catalog.search(q["q"], q["kind"], limit: 8) }
      end
    end
    private_class_method :excerpt, :normalize_operations, :normalize_fill, :normalize_code,
                         :material_suggestions, :expand_revision, :lookup
  end
end
