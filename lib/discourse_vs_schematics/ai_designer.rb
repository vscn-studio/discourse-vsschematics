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
      Then return {"name":"...","reply":"short description of this change","operations":[...]}.
      For a revision, you may return "append_operations" instead of "operations" to overlay changes on the previous plan.
      Otherwise return the complete design. Preserve previous work unless asked to change it.
      Each operation fills an inclusive cuboid: {"block":"game:planks-oak-ns","from":[0,0,0],"to":[6,0,5]}.
      Coordinates are [x,y,z], y points up, 0..63 per axis. Omit to for one block. Later fills overwrite
      earlier ones. Use game:air to carve rooms, windows or openings. Fluids have their own layer.
      For a catalog block with Decor behavior, set "face" to north/east/south/west/up/down.
      Its coordinates refer to the supporting solid block. Place the support in the design too.
      Follow requested dimensions and orientation (north is -z, east is +x). For inhabited buildings, lay the foundation,
      enclose walls, carve a connected interior and two-block-high doorways, then add roof, windows and fixtures.
      Check that later fills keep entrances open and stairs connect floors. Scale detail to the request.
      Use at most 256 operations, 32768 placed blocks,
      128 different block codes and 262144 visited cells across all operations.
      For a stocked single chest, use game:chest-north/south/east/west and add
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
        begin
          output = parse(raw)
          unless output.is_a?(Hash) && output.key?("lookup")
            return AiBlueprint.new(expand_revision(output, parent), catalog)
          end
          raise AiBlueprint::Invalid, "No lookups left. Finish with the supplied palette." if lookup_rounds.zero?
          results = lookup(catalog, output["lookup"])
          lookup_rounds -= 1
          feedback = { results: results, lookup_rounds_left: lookup_rounds }
          phase = "using_materials"
        rescue AiBlueprint::Invalid => e
          raise if repair_attempts.zero?
          repair_attempts -= 1
          phase = "repairing"
          feedback = { correct_design: e.message, lookup_rounds_left: lookup_rounds }
        end
        prior = raw.is_a?(String) && raw.valid_encoding? ? raw[0, 12_000] : ""
        messages << { type: :model, content: prior } << { type: :user, content: JSON.generate(feedback) }
      end
    end

    def self.parse(raw)
      unless raw.is_a?(String) && raw.valid_encoding? && raw.bytesize <= MAX_RESPONSE_BYTES
        raise AiBlueprint::Invalid, "Return a compact blueprint JSON object."
      end
      JSON.parse(raw.strip.sub(/\A```(?:json)?\s*/i, "").sub(/\s*```\z/, ""))
    rescue JSON::ParserError
      raise AiBlueprint::Invalid, "The JSON was incomplete or malformed. Use fewer, larger cuboid fills and return one complete object."
    end

    def self.expand_revision(output, parent)
      return output unless output.is_a?(Hash) && output.key?("append_operations")
      additions = output["append_operations"]
      unless parent && !output.key?("operations") && additions.is_a?(Array) && additions.any?
        raise AiBlueprint::Invalid, "Use append_operations only for additions to a previous design, or return the complete operations array."
      end
      output.except("append_operations").merge("operations" => parent.plan.fetch("operations") + additions)
    end

    def self.lookup(catalog, queries)
      unless queries.is_a?(Array) && queries.size.between?(1, 8)
        raise AiBlueprint::Invalid, "Use 1 to 8 lookup queries."
      end
      queries.map do |q|
        unless q.is_a?(Hash) && q["q"].is_a?(String) && q["q"].strip.size.between?(1, 120) &&
                 [nil, "block", "item"].include?(q["kind"])
          raise AiBlueprint::Invalid, "Each lookup needs a short q string and an optional block or item kind."
        end
        { q: q["q"], matches: catalog.search(q["q"], q["kind"], limit: 8) }
      end
    end
    private_class_method :parse, :expand_revision, :lookup
  end
end
