# frozen_string_literal: true

module ::DiscourseVsSchematics
  class AiDesigner
    DETAIL_LEVELS = {
      "simple" => "Use a compact footprint and few cuboid fills. Prioritize the requested silhouette and function.",
      "balanced" => "Define a recognizable silhouette, structural frame, entrances and a usable interior.",
      "detailed" => "Add depth to the facade, vary the roofline and furnish spaces for their purpose. Use repeated cuboids for trim, beams and recessed windows."
    }.freeze
    MAX_RESPONSE_BYTES = 128 * 1024

    INSTRUCTIONS = <<~TEXT.freeze
      Design buildable Vintage Story blueprints. Reply in the builder's language. Output one JSON object.
      The catalog is for the selected game version. Use exact namespaced codes from its rows.
      To find additional blocks, items, orientations or traits, first return {"lookup":[{"q":"oak stairs","kind":"block"},{"q":"stick","kind":"item"}]}.
      Prefer the supplied palette. Only request a lookup for missing materials, up to 8 short English or Chinese queries per round.
      lookup_rounds_left gives the remaining budget. With zero left, finish using known codes.
      On a correction, use the exact codes in material_suggestions or the supplied catalog. Check every occurrence.
      A finished design has a name (1 to 100 characters), a reply describing the change (1 to 1600 characters),
      and an operations array. Example: {"name":"Oak platform","reply":"An oak floor.","operations":[{"block":"game:planks-oak-ns","from":[0,0,0],"to":[4,0,4]}]}.
      For a revision, you may return "append_operations" instead of "operations" to overlay changes on the previous plan.
      Otherwise return the complete design. Preserve previous work unless asked to change it.
      Each operation fills one inclusive cuboid. Combine adjacent fills so the whole design fits in the response.
      Coordinates are [x,y,z], y points up, 0..63 per axis. Omit to for one block. Later fills overwrite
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
      Voxel cuboids use inclusive local 0..15 coordinates, up to 64 per chiseled block.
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
      phase = "running"
      loop do
        yield phase if block_given?
        raw = provider.complete(INSTRUCTIONS, messages) do
          yield "receiving" if phase == "running" && block_given?
        end
        materials = []
        begin
          output = parse(raw)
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
          suggestions = material_suggestions(catalog, materials)
          feedback[:material_suggestions] = suggestions unless suggestions.empty?
        end
        prior = raw.is_a?(String) ? raw.byteslice(0, 48_000).force_encoding("UTF-8").scrub[0, 12_000] : ""
        messages << { type: :model, content: prior } << { type: :user, content: JSON.generate(feedback) }
      end
    end

    def self.parse(raw)
      unless raw.is_a?(String) && raw.bytesize <= MAX_RESPONSE_BYTES
        raise AiBlueprint::Invalid.new("Return one compact blueprint JSON object.", reason: "json")
      end
      text = raw.dup.force_encoding("UTF-8")
      raise AiBlueprint::Invalid.new("Return UTF-8 JSON.", reason: "json") unless text.valid_encoding?
      text = text.strip
      # Strip prose or Markdown around one object. Retain all structural delimiters
      # so multiple documents, array wrappers and truncated plans still fail validation.
      unless text.start_with?("{") && text.end_with?("}")
        first = text.index(/[{}\[\]]/)
        last = text.rindex(/[{}\[\]]/)
        text = text[first..last] if first && text[first] == "{" && text[last] == "}"
      end
      JSON.parse(text)
    rescue JSON::ParserError
      raise AiBlueprint::Invalid.new(
        "The JSON was incomplete or malformed. Use fewer, larger cuboid fills and return one complete object.",
        reason: "json"
      )
    end

    # Normalize only freshly parsed model output, before merging a revision with its parent.
    def self.normalize_operations(output)
      return [] unless output.is_a?(Hash)
      operations = output["append_operations"] || output["operations"]
      return [] unless operations.is_a?(Array) && operations.size <= AiBlueprint::MAX_OPERATIONS
      materials = []
      operations.each do |op|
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
    private_class_method :parse, :normalize_operations, :normalize_fill, :normalize_code,
                         :material_suggestions, :expand_revision, :lookup
  end
end
