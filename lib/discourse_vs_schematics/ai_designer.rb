# frozen_string_literal: true

module ::DiscourseVsSchematics
  class AiDesigner
    INSTRUCTIONS = <<~TEXT.freeze
      Design buildable Vintage Story blueprints. Reply in the builder's language. Output one JSON object.
      The catalog is for the selected game version. Use exact namespaced codes from its rows.
      To find additional blocks, items, orientations or traits, first return {"lookup":[{"q":"oak stairs","kind":"block"},{"q":"stick","kind":"item"}]}.
      You may make two lookup rounds, up to 8 short queries per round. Try exact codes or short English or Chinese names.
      Then return {"name":"...","reply":"short description of this change","operations":[...]}.
      Always return the complete revised design. Preserve previous work unless asked to change it.
      Each operation fills an inclusive cuboid: {"block":"game:planks-oak-ns","from":[0,0,0],"to":[6,0,5]}.
      Coordinates are [x,y,z], y points up, 0..63 per axis. Omit to for one block. Later fills overwrite
      earlier ones. Use game:air to carve rooms, windows or openings. Fluids have their own layer.
      For a catalog block with Decor behavior, set "face" to north/east/south/west/up/down.
      Its coordinates refer to the supporting solid block. Place the support in the design too.
      Build interiors and accessible openings. Use at most 256 operations, 32768 placed blocks,
      128 different block codes and 262144 visited cells across all operations.
      For a stocked single chest, use game:chest-north/south/east/west and add
      "contents":[{"item":"game:stick","count":3}]. A stack may use "block" instead of "item".
      Allow 16 stacks per chest and respect catalog stack limits. Standalone items go in chests.
      For a single game:chiseledblock, include "voxels":[{"block":"game:cobblestone-granite","from":[0,0,0],"to":[15,7,15]}].
      Voxel cuboids use inclusive local 0..15 coordinates, up to 64 per chiseled block.
      Use the exact version's registered variants for stairs, slabs, roofing, light sources and other special blocks.
    TEXT

    def self.generate(catalog, provider, prompt, parent)
      input = {
        version: catalog.version,
        request: prompt,
        previous: parent&.plan,
        conversation: parent&.conversation,
        catalog: (catalog.starters + catalog.search(prompt)).uniq { |r| [r["kind"], r["code"]] }
      }
      messages = [{ type: :user, content: JSON.generate(input) }]
      3.times do |round|
        yield if block_given?
        raw = provider.complete(INSTRUCTIONS, messages)
        raise AiBlueprint::Invalid unless raw.is_a?(String) && raw.bytesize <= 128 * 1024
        json = raw.strip.sub(/\A```(?:json)?\s*/i, "").sub(/\s*```\z/, "")
        output = JSON.parse(json)
        return AiBlueprint.new(output, catalog) unless output.is_a?(Hash) && output.key?("lookup")
        queries = output["lookup"]
        unless round < 2 && queries.is_a?(Array) && queries.size.between?(1, 8)
          raise AiBlueprint::Invalid
        end
        results =
          queries.map do |q|
            unless q.is_a?(Hash) && q["q"].is_a?(String) && q["q"].size.between?(1, 120) &&
                     [nil, "block", "item"].include?(q["kind"])
              raise AiBlueprint::Invalid
            end
            { q: q["q"], matches: catalog.search(q["q"], q["kind"], limit: 8) }
          end
        messages << { type: :model, content: json } <<
          { type: :user, content: JSON.generate(results) }
      end
    rescue JSON::ParserError
      raise AiBlueprint::Invalid
    end
  end
end
