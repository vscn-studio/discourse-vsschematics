# frozen_string_literal: true

require "digest"
require "json"
require "zip"
require "zlib"

module ::DiscourseVsSchematics
  class ExportPackage
    class Invalid < StandardError
      attr_reader :reason, :filename

      def initialize(reason, filename = nil)
        @reason = reason
        @filename = filename
        super([reason, filename].compact.join(" "))
      end
    end

    attr_reader :manifest, :files

    def initialize(parts, max_bytes:)
      invalid!(:files) unless parts.is_a?(Array) && parts.length.between?(4, 40)
      @files = {}
      total = 0
      parts.each do |part|
        unless part.respond_to?(:tempfile) &&
                 part.respond_to?(:original_filename)
          invalid!(:files)
        end
        name = part.original_filename
        unless basename?(name) && !@files.key?(name) &&
                 part.tempfile.size.positive?
          invalid!(:files)
        end
        total += part.tempfile.size
        invalid!(:size) if total > max_bytes
        @files[name] = part.tempfile
      end

      file = @files["preview.json"]
      invalid!(:missing, "preview.json") unless file
      invalid!(:manifest) if file.size > 512 * 1024
      json = File.read(file.path, encoding: "bom|utf-8")
      invalid!(:manifest) unless json.valid_encoding?
      @manifest = JSON.parse(json)
      validate_manifest!
      blueprint = manifest.fetch("blueprintFile")
      expected = [
        blueprint,
        "preview.json",
        "preview.mesh",
        *atlases.pluck("file")
      ]
      expected.each { |name| invalid!(:missing, name) unless @files.key?(name) }
      invalid!(:files) unless expected.sort == @files.keys.sort
      validate_blueprint!(blueprint)
      validate_mesh!
      atlases.each { |atlas| validate_png!(atlas) }
    rescue JSON::ParserError, EncodingError
      invalid!(:manifest)
    end

    private

    def invalid!(reason, name = nil)
      raise Invalid.new(reason, name)
    end

    def basename?(name)
      name.is_a?(String) && name.valid_encoding? &&
        name.bytesize.between?(1, 255) && !name.match?(%r{[/\\[:cntrl:]]}) &&
        !%w[. ..].include?(name)
    end

    def atlases
      manifest["atlases"]
    end

    def nonnegative_int?(number)
      number.is_a?(Integer) && number.between?(0, 2_147_483_647)
    end

    def text?(value)
      value.is_a?(String) && value.valid_encoding? && !value.include?("\0")
    end

    def validate_manifest!
      m = manifest
      invalid!(:manifest) unless m.is_a?(Hash) && m["formatVersion"] == 1
      unless %w[name author description gameVersion].all? { |key|
               text?(m[key])
             }
        invalid!(:manifest)
      end
      invalid!(:manifest) if m["name"].strip.empty?
      unless basename?(m["blueprintFile"]) &&
               /\.vsbp\z/i.match?(m["blueprintFile"])
        invalid!(:manifest)
      end
      unless m["meshFile"] == "preview.mesh" && m["meshSha256"].is_a?(String) &&
               /\A[0-9a-f]{64}\z/i.match?(m["meshSha256"])
        invalid!(:manifest)
      end
      unless %w[blockCount materialCount].all? { |key|
               nonnegative_int?(m[key])
             }
        invalid!(:manifest)
      end
      dims = m["dimensions"]
      unless dims.is_a?(Hash) &&
               %w[x y z].all? { |axis| nonnegative_int?(dims[axis]) }
        invalid!(:manifest)
      end
      mods = m["requiredMods"]
      unless mods.is_a?(Array) &&
               mods.all? { |mod|
                 mod.is_a?(Hash) &&
                   %w[id name version].all? { |key| text?(mod[key]) }
               }
        invalid!(:manifest)
      end
      unless atlases.is_a?(Array) && atlases.size.between?(1, 37)
        invalid!(:manifest)
      end
      atlases.each do |atlas|
        unless atlas.is_a?(Hash) && atlas["file"].is_a?(String) &&
                 /\Aatlas-\d+\.png\z/.match?(atlas["file"]) &&
                 atlas["textureId"].is_a?(Integer) &&
                 %w[width height].all? { |key|
                   atlas[key].is_a?(Integer) && atlas[key].between?(1, 16_384)
                 }
          invalid!(:manifest)
        end
      end
      unless atlases.pluck("file").uniq.size == atlases.size &&
               atlases.pluck("textureId").uniq.size == atlases.size
        invalid!(:manifest)
      end

      # Only index the published fields. The original preview.json is served verbatim.
      @manifest =
        m.slice(
          *%w[
            formatVersion
            name
            author
            description
            gameVersion
            blueprintFile
            meshFile
            meshSha256
            blockCount
            materialCount
          ]
        )
      @manifest["dimensions"] = dims.slice("x", "y", "z")
      @manifest["requiredMods"] = mods.map do |mod|
        mod.slice("id", "name", "version")
      end
      @manifest["atlases"] = m
        .fetch("atlases")
        .map { |atlas| atlas.slice("textureId", "file", "width", "height") }
    end

    def validate_blueprint!(name)
      Zip::File.open(@files.fetch(name).path) do |zip|
        unless %w[manifest.json schematic.json].all? { |entry|
                 file = zip.find_entry(entry)
                 file && !file.directory? && file.size.positive?
               }
          invalid!(:blueprint, name)
        end
      end
    rescue Zip::Error, EOFError, IOError, Zlib::Error
      invalid!(:blueprint, name)
    end

    def validate_mesh!
      path = @files.fetch("preview.mesh").path
      unless Digest::SHA256
               .file(path)
               .hexdigest
               .casecmp?(manifest.fetch("meshSha256"))
        invalid!(:checksum)
      end
      File.open(path, "rb") do |io|
        header = io.read(28)
        invalid!(:mesh) unless header&.bytesize == 28
        magic, version, vertices, indices, textures, faces, stride =
          header.unpack("a4l<6")
        unless magic == "BWPM" && version == 1 && vertices.positive? &&
                 faces.positive? && [3, 6].include?(stride) &&
                 indices == faces * stride && textures == atlases.size
          invalid!(:mesh)
        end
        unless io.size ==
                 28 + vertices * 24 + indices * 4 + textures * 4 + faces
          invalid!(:mesh)
        end
        # Position and UV arrays are little-endian floats, followed by packed RGBA.
        check_words!(io, vertices * 5, "e*", &:finite?)
        io.seek(vertices * 4, IO::SEEK_CUR)
        check_words!(io, indices, "L<*") { |index| index < vertices }
        unless io.read(textures * 4).unpack("l<*") == atlases.pluck("textureId")
          invalid!(:mesh)
        end
        unless io.read(faces).each_byte.all? { |index| index < textures }
          invalid!(:mesh)
        end
      end
    end

    def check_words!(io, count, format, &valid)
      while count.positive?
        length = [count, 16_384].min
        invalid!(:mesh) unless io.read(length * 4).unpack(format).all?(&valid)
        count -= length
      end
    end

    def validate_png!(atlas)
      name = atlas.fetch("file")
      File.open(@files.fetch(name).path, "rb") do |io|
        invalid!(:atlas, name) unless io.read(8) == "\x89PNG\r\n\x1A\n".b
        header_seen = false
        has_pixels = false
        until io.eof?
          chunk = io.read(8)
          invalid!(:atlas, name) unless chunk.bytesize == 8
          length, type = chunk.unpack("Na4")
          invalid!(:atlas, name) if length > io.size - io.pos - 4
          data = io.read(length)
          crc = io.read(4).unpack1("N")
          invalid!(:atlas, name) unless Zlib.crc32(data, Zlib.crc32(type)) == crc
          # Ancillary chunks can contain compressed text. Their CRC suffices here.
          unless header_seen
            invalid!(:atlas, name) unless type == "IHDR" && length == 13 &&
              data.unpack("N2") == atlas.values_at("width", "height")
            header_seen = true
            next
          end
          invalid!(:atlas, name) if type == "IHDR"
          has_pixels = true if type == "IDAT" && length.positive?
          if type == "IEND"
            invalid!(:atlas, name) unless has_pixels && length.zero? && io.eof?
            return
          end
        end
      end
      invalid!(:atlas, name)
    end
  end
end
