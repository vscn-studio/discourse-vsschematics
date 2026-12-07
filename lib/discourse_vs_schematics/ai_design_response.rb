# frozen_string_literal: true

require "json"
require "strscan"

module ::DiscourseVsSchematics
  # One instance per generation. A prefix is only a checkpoint for the next
  # model call. Only a complete reply can leave parse and reach AiBlueprint.
  class AiDesignResponse
    MAX_BYTES = 128 * 1024

    attr_reader :partial

    def parse(raw, limited: false)
      raise json_error(limited) unless raw.is_a?(String) && raw.bytesize <= MAX_BYTES
      text = raw.dup.force_encoding("UTF-8")
      raise json_error(limited) unless text.valid_encoding?

      text = text.delete_prefix("\uFEFF").strip
      while text.match?(/\A<(?:think|thinking)>/i)
        raise json_error(limited) unless text.sub!(%r{\A<(think|thinking)>.*?</\1>\s*}mi, "")
      end
      # Keep structural delimiters so array wrappers and multiple documents cannot
      # be mistaken for one blueprint when removing prose or Markdown fences.
      first = text.index(/[{}\[\]]/)
      text = text[first..] if first && text[first] == "{"
      last = text.rindex(/[{}\[\]]/)
      document = last && text[last] == "}" ? text[0..last] : text

      begin
        output = JSON.parse(document)
      rescue JSON::ParserError
        if (prefix = operation_prefix(text))
          @partial = continued_design(prefix)
        end
        raise json_error(limited)
      end
      output = continued_design(output) if output.is_a?(Hash) && output.key?("remaining_operations")
      @partial = nil unless output.is_a?(Hash) && output.key?("lookup")
      output
    end

    private

    def json_error(limited)
      if limited
        AiBlueprint::Invalid.new("The response hit the output token limit. Use fewer, larger fills and compact JSON.",
                                 reason: "output_limit")
      else
        AiBlueprint::Invalid.new("The JSON was incomplete or malformed. Return one compact, complete JSON object.",
                                 reason: "json")
      end
    end

    def continued_design(design)
      if design.key?("remaining_operations")
        additions = design["remaining_operations"]
        unless @partial && design.size == 1 && additions.is_a?(Array)
          raise AiBlueprint::Invalid, "Use remaining_operations only when asked to continue an interrupted design."
        end
        key = @partial.key?("append_operations") ? "append_operations" : "operations"
        design = @partial.merge(key => @partial.fetch(key) + additions)
      end

      limit = AiBlueprint::MAX_OPERATIONS
      if (design["operations"] || design.fetch("append_operations")).size > limit
        raise AiBlueprint::Invalid.new("Use at most #{limit} operations. Combine adjacent fills.",
                                       reason: "operations", limit: limit)
      end
      raise json_error(false) if JSON.generate(design).bytesize > MAX_BYTES
      design
    end

    def operation_prefix(text)
      scanner = StringScanner.new(text)
      return unless scanner.scan(/\{/)
      closers = ["}"]
      boundary = nil
      while scanner.skip_until(/["{}\[\]]/)
        case token = scanner.matched
        when '"'
          # Consume a quoted string including escapes, or stop inside the cut-off string.
          break unless scanner.skip(/(?:\\.|[^"\\])*"/m)
        when "{", "["
          closers << (token == "{" ? "}" : "]")
          return if closers.size > 100
        else
          return unless token == closers.pop
          return if closers.empty? # A closed or concatenated document needs a full correction.
          boundary = scanner.pos if closers.size == 2 && closers.last == "]"
        end
      end
      return unless boundary
      tail = text.byteslice(boundary..).strip
      return unless tail.empty? || tail == "]" || tail.match?(/\A,\s*(?:\z|[\[{])/)
      # Reparse once at the byte boundary of the last whole array member.
      # JSON.parse still checks the entire prefix, including nested inventories and voxels.
      prefix = JSON.parse(text.byteslice(0, boundary) + "]}")
      return prefix if prefix.keys == ["remaining_operations"]
      list = prefix["operations"] || prefix["append_operations"]
      prefix if prefix.size == 3 && prefix.key?("name") && prefix.key?("reply") && list.is_a?(Array)
    rescue JSON::ParserError
      nil
    end
  end
end
