# frozen_string_literal: true

module ::DiscourseVsSchematics
  # Vintage Story TreeAttribute uses BinaryWriter strings, little-endian integers
  # and an unframed Ascii85 encoding inside BlockSchematic.BlockEntities.
  module SchematicTree
    module_function

    def string(value)
      size = value.bytesize
      prefix = +"".b
      while size >= 128
        prefix << ((size & 127) | 128)
        size >>= 7
      end
      (prefix << size) + value.b
    end

    def field(type, key, bytes)
      type.chr.b + string(key) + bytes
    end

    def tree(fields)
      fields.join.b + "\0".b
    end

    def encode(bytes)
      bytes
        .bytes
        .each_slice(4)
        .map do |group|
          length = group.size
          value = group.pack("C*").ljust(4, "\0").unpack1("N")
          next "z" if value.zero? && length == 4
          digits =
            Array.new(5) do
              value, digit = value.divmod(85)
              digit + 33
            end
          digits.reverse.first(length + 1).pack("C*")
        end
        .join
    end

    def chest(code, stacks)
      slots =
        stacks.map.with_index do |(kind, id, count), index|
          # ItemstackAttribute writes isNull, EnumItemClass, ID, count and the stack attribute tree.
          field(7, index.to_s, [0, kind == "item" ? 1 : 0, id, count, 0].pack("CV3C"))
        end
      inventory = tree([field(1, "qslots", [16].pack("V")), field(6, "slots", tree(slots))])
      encode(
        tree(
          [
            field(5, "blockCode", string(code)),
            field(5, "forBlockCode", string(code)),
            field(5, "type", string("normal-generic")),
            field(6, "inventory", inventory)
          ]
        )
      )
    end

    def chisel(code, materials, cuboids)
      fields = [field(5, "blockCode", string(code)), field(1, "rotation", [360 << 10].pack("V"))]
      {
        "materials" => materials,
        "cuboids" => cuboids,
        "originalCuboids" => cuboids
      }.each { |key, array| fields << field(11, key, [array.length, *array].pack("V*")) }
      encode(tree(fields))
    end
  end
end
