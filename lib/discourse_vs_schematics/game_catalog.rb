# frozen_string_literal: true

require "json"
require "zlib"

module ::DiscourseVsSchematics
  class GameCatalog
    DIRECTORY = File.expand_path("../../data/catalog", __dir__)
    snapshots =
      Dir
        .children(DIRECTORY)
        .filter_map { |name| name[/\A(1\.(?:22|23)\.\d+(?:-(?:rc|pre)\.\d+)?)\.jsonl\.gz\z/, 1] }
    VERSIONS =
      snapshots
        .sort_by { |v| Gem::Version.new(v) }
        .reverse
        .partition { |v| !v.include?("-") }
        .flatten
        .freeze
    STARTERS = %w[
      cobblestone-granite
      stonebrick-granite
      planks-oak-ns
      log-placed-oak-ud
      glass-plain
      plankstairs-oak-up-north-free
      plankstairs-oak-up-south-free
      plankslab-oak-down-free
      shingleblock-copper
      torch-basic-lit-up
      chest-north
      soil-medium-normal
      water-still-7
      chiseledblock
    ].freeze
    MODEL_FIELDS = %w[
      code
      id
      kind
      en
      zh
      variants
      material
      class
      entity
      behaviors
      draw
      boxes
      rotation
      light
      tool
      stack
      fluid
    ].freeze
    CACHE = {}
    LOCK = Mutex.new

    def self.for(version)
      raise ArgumentError unless VERSIONS.include?(version)
      LOCK.synchronize do
        catalog = CACHE.delete(version) || new(version)
        CACHE.shift if CACHE.size >= 2
        CACHE[version] = catalog
      end
    end

    attr_reader :version

    def initialize(version)
      @version = version
      @rows = { "block" => {}, "item" => {} }
      @index = []
      Zlib::GzipReader.open(File.join(DIRECTORY, "#{version}.jsonl.gz")) do |io|
        io.each_line do |line|
          row = JSON.parse(line, freeze: true)
          @rows.fetch(row.fetch("kind"))[row.fetch("code")] = row
          words = row.values_at("code", "en", "zh", "class", "material", "entity", "tool")
          @index << [row, words.compact.join(" ").downcase]
        end
      end
    end

    def find(kind, code)
      @rows.fetch(kind)[code]
    end

    def starters
      STARTERS.filter_map { |code| find("block", "game:#{code}")&.slice(*MODEL_FIELDS) }
    end

    def search(query, kind = nil, limit: 10)
      query = query.to_s.strip.downcase[0, 120]
      return [] if query.empty?
      words = query.scan(/[a-z0-9]+|\p{Han}+/).uniq.first(12)
      return [] if words.empty?
      matches =
        @index.filter_map do |row, text|
          next if kind && row["kind"] != kind
          score = words.count { |word| text.include?(word) }
          next if score.zero?
          score += 20 if text.include?(query)
          score += 40 if [row["code"], row["code"].delete_prefix("game:")].include?(query)
          [score, row]
        end
      matches
        .max_by(limit) { |score, row| [score, -row["code"].size] }
        .map { |_, row| row.slice(*MODEL_FIELDS) }
    end
  end
end
