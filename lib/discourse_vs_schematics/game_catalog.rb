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
      stonebricks-granite
      planks-oak-ns
      log-placed-oak-ud
      glass-plain
      plankstairs-oak-up-north-free
      plankstairs-oak-up-south-free
      plankslab-oak-down-free
      slantedroofing-thatch-north-free
      slantedroofing-thatch-south-free
      door-solid-oak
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
      light
      tool
      stack
      fluid
    ].freeze
    PALETTE_FIELDS = %w[code kind en zh].freeze
    STOP_WORDS = %w[
      a an the of in on to by for is at it with and or from make build game block item x
      一个 一间 一座 一栋
    ].freeze
    CACHE = {}
    LOCK = Mutex.new

    def self.code?(value)
      value.is_a?(String) && value.bytesize <= 128 && value.ascii_only? &&
        /\A[a-z0-9_-]+:[a-z0-9][a-z0-9_.\/-]*\z/.match?(value)
    end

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
      @search_lock = Mutex.new
      Zlib::GzipReader.open(File.join(DIRECTORY, "#{version}.jsonl.gz")) do |io|
        io.each_line do |line|
          row = JSON.parse(line, freeze: true)
          @rows.fetch(row.fetch("kind"))[row.fetch("code")] = row
        end
      end
    end

    def find(kind, code)
      @rows.fetch(kind)[code]
    end

    def starters
      blocks = STARTERS.filter_map { |code| find("block", "game:#{code}") }
      blocks + [find("item", "game:stick")].compact
    end

    def search(query, kind = nil, limit: 10)
      query = query.to_s.strip.downcase[0, 2000]
      return [] if query.empty?
      code = query.start_with?("game:") ? query : "game:#{query}"
      exact = (kind ? [kind] : @rows.keys).filter_map { |k| find(k, code) }
      return exact.map { |row| row.slice(*MODEL_FIELDS) } if exact.any?

      words = (terms(query) - STOP_WORDS).first(64)
      return [] if words.empty?
      rows, postings = search_index
      scores = Hash.new(0)
      words.each do |term|
        matches = postings[term]
        next unless matches
        weight = Math.log(1.0 + rows.size.fdiv(matches.size))
        matches.each { |i| scores[i] += weight unless kind && rows[i]["kind"] != kind }
      end
      scores.max_by(limit) do |i, score|
        row = rows[i]
        named = [row["en"], row["zh"]].any? { |s| s && query.include?(s.downcase) }
        [score + (named ? 10 : 0), -row["code"].size, -i]
      end.map { |i, _| rows[i].slice(*MODEL_FIELDS) }
    end

    private

    def terms(text)
      text.downcase.scan(/[a-z0-9]+|\p{Han}+/).flat_map do |word|
        if word.match?(/\p{Han}/) && word.size > 1
          word.each_char.each_cons(2).map(&:join)
        elsif word.match?(/[[:alpha:]]/) && !word.match?(/\A\d+x\d+\z/)
          word
        else
          []
        end
      end.uniq
    end

    def search_index
      @search_lock.synchronize do
        @search_index ||= begin
          rows = @rows.values.flat_map(&:values)
          postings = {}
          rows.each_with_index do |row, i|
            fields = row.values_at("code", "en", "zh", "class", "material", "entity", "tool", "behaviors")
            text = fields.join(" ")
            tokens = terms(text) | row["zh"].to_s.scan(/\p{Han}/)
            tokens.each { |term| (postings[term] ||= []) << i }
          end
          [rows, postings]
        end
      end
    end
  end
end
