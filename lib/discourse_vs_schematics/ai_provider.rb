# frozen_string_literal: true

require "net/http"
require "timeout"
require "json"

module ::DiscourseVsSchematics
  class AiProvider
    class Unavailable < StandardError
    end
    class InvalidConfig < StandardError
    end
    class Failed < StandardError
    end
    class TimedOut < Failed
    end
    class OutputLimit < Failed
      attr_reader :content

      def initialize(content)
        super("Model output limit reached")
        @content = content
      end
    end

    MAX_BODY_BYTES = 512 * 1024
    MAX_STREAM_BYTES = 16 * 1024 * 1024

    STREAMING_UNSUPPORTED = /
      stream(?:ing)?[^\n]{0,80}(?:not\s+supported|unsupported|must\s+be\s+false|disabled) |
      (?:unsupported|does\s+not\s+support|unknown\s+parameter)[^\n]{0,80}\bstream(?:ing)?\b
    /ix

    def self.encryptor
      key = Rails.application.key_generator.generate_key("vsschematics-ai-job", 32)
      ActiveSupport::MessageEncryptor.new(key, cipher: "aes-256-gcm", serializer: JSON)
    end

    def self.for_job(turn, token)
      return new(turn.user, "community", {}) if token.nil?
      options = encryptor.decrypt_and_verify(token, purpose: turn.request_id)
      raise InvalidConfig unless options
      new(turn.user, "custom", options.symbolize_keys)
    rescue ActiveSupport::MessageEncryptor::InvalidMessage
      raise InvalidConfig
    end

    def job_token(turn)
      return if @community
      self.class.encryptor.encrypt_and_sign(
        { endpoint: @uri.to_s, model: @model, api_key: @key },
        purpose: turn.request_id,
        expires_in: AiTurn::PENDING_LIFETIME
      )
    end

    def self.community_model
      unless defined?(::DiscourseAi::Completions::Llm) && defined?(::LlmModel) &&
               SiteSetting.discourse_ai_enabled
        return
      end
      id = SiteSetting.vsschematics_ai_model_id
      id = SiteSetting.ai_default_llm_model if id.zero?
      ::LlmModel.find_by(id: id) if id.present?
    end

    def initialize(user, mode, options)
      @user = user
      case mode
      when "community"
        @community = self.class.community_model || raise(Unavailable)
      when "custom"
        @uri = URI.parse(options[:endpoint].to_s.strip)
        @model = options[:model].to_s.strip
        @key = options[:api_key].to_s
        unless @uri.is_a?(URI::HTTPS) && @uri.hostname.present? && !@uri.userinfo && !@uri.query &&
                 !@uri.fragment && @uri.to_s.bytesize <= 2048 && @model.size.between?(1, 200) &&
                 @key.bytesize <= 4096 && !@key.match?(/[[:cntrl:]]/)
          raise InvalidConfig
        end
        path = @uri.path.sub(%r{/+\z}, "")
        @uri.path = path.end_with?("/chat/completions") ? path : "#{path}/chat/completions"
      else
        raise InvalidConfig
      end
    rescue URI::InvalidURIError
      raise InvalidConfig
    end

    def complete(instructions, messages, &on_content)
      timeout = SiteSetting.vsschematics_ai_request_timeout_seconds
      tokens = SiteSetting.vsschematics_ai_max_output_tokens
      streaming = SiteSetting.vsschematics_ai_streaming
      Timeout.timeout(timeout) do
        if @community
          community_completion(instructions, messages, tokens, streaming, &on_content)
        else
          chat = [{ role: "system", content: instructions }]
          messages.each do |m|
            chat << { role: m[:type] == :model ? "assistant" : "user", content: m[:content] }
          end
          custom_completion(chat, tokens, streaming, timeout, &on_content)
        end
      end
    rescue Failed
      raise
    rescue Timeout::Error, Errno::ETIMEDOUT
      raise TimedOut
    rescue StandardError => e
      # Provider exception text can contain request headers or provider response bodies.
      Rails.logger.warn("[vsschematics] AI completion failed (#{e.class.name})")
      # Discourse AI's HTTP adapters wrap non-200 responses with the upstream body.
      if defined?(::DiscourseAi::Completions::Endpoints::Base::CompletionFailed) &&
           e.is_a?(::DiscourseAi::Completions::Endpoints::Base::CompletionFailed) &&
           /gateway[ -]time[ -]?out|["'](?:status|code)["']\s*:\s*"?504\b/i.match?(e.message)
        raise TimedOut
      end
      raise Failed
    end

    private

    def community_completion(instructions, messages, tokens, streaming, &on_content)
      limit = @community.max_output_tokens.to_i
      prompt = ::DiscourseAi::Completions::Prompt.new(instructions, messages: messages)
      streamed = +""
      received_parts = false
      if streaming
        on_partial = proc do |partial|
          fragment = visible_text(partial)
          next if fragment.empty?
          received_parts ||= !partial.is_a?(String)
          append_content(streamed, fragment, &on_content)
        end
      end
      result = ::DiscourseAi::Completions::Llm.proxy(@community).generate(
        prompt,
        user: @user,
        max_tokens: limit.positive? ? [tokens, limit].min : tokens,
        feature_name: "vsschematics_ai",
        &on_partial
      )
      # Some Discourse AI adapters only include string deltas in the assembled reply.
      assembled = visible_text(result)
      received_parts || assembled.empty? ? streamed : assembled
    end

    def custom_completion(messages, tokens, streaming, timeout, &on_content)
      detector = ::FinalDestination::SSRFDetector
      ips = detector.lookup_and_filter_ips(@uri.hostname, timeout: 5)
      # Site-wide trusted internal hosts are for administrators' integrations.
      # A member-supplied endpoint must resolve to a public address even on those hosts.
      ip = ips.find { |address| detector.ip_allowed?(address) } || raise(Failed)
      http = ::FinalDestination::HTTP.new(@uri.hostname, @uri.port, nil)
      http.ipaddr = ip
      http.use_ssl = true
      http.open_timeout = 8
      http.read_timeout = timeout
      http.write_timeout = 10
      request = Net::HTTP::Post.new(@uri.request_uri, "Content-Type" => "application/json")
      request["Authorization"] = "Bearer #{@key}" unless @key.empty?
      reasoning_model = @model.split("/").last.to_s.match?(/\A(?:o\d|gpt-5)(?:[-.]|\z)/i)
      token_field = reasoning_model ? :max_completion_tokens : :max_tokens
      payload = { model: @model, messages: messages, token_field => tokens }
      payload[:stream] = true if streaming
      http.start do |connection|
        loop do
          request.body = JSON.generate(payload)
          connection.request(request) do |response|
            raise TimedOut if %w[408 504 524].include?(response.code)
            if payload[:stream] && %w[400 422].include?(response.code)
              raise Failed unless STREAMING_UNSUPPORTED.match?(read_body(response))
              payload.delete(:stream)
              next
            end
            raise Failed unless response.is_a?(Net::HTTPSuccess)
            return read_stream(response, &on_content) if response.content_type == "text/event-stream"
            choice = JSON.parse(read_body(response)).fetch("choices").fetch(0)
            content = visible_text(choice.dig("message", "content"))
            finished?(choice["finish_reason"], content)
            return content
          end
        end
      end
    end

    def read_body(response)
      body = +"".b
      response.read_body do |chunk|
        raise Failed if body.bytesize + chunk.bytesize > MAX_BODY_BYTES
        body << chunk
      end
      body
    end

    def read_stream(response, &on_content)
      # Use a binary buffer because an HTTP chunk can split a UTF-8 character or an SSE delimiter.
      buffer = +"".b
      content = +""
      received = 0
      response.read_body do |chunk|
        received += chunk.bytesize
        raise Failed if received > MAX_STREAM_BYTES
        buffer << chunk.b
        while (boundary = buffer.match(/\r?\n\r?\n/))
          event = buffer.slice!(0, boundary.end(0))
          return content if append_event(event, content, &on_content)
        end
        raise Failed if buffer.bytesize > MAX_BODY_BYTES
      end
      return content if append_event(buffer, content, &on_content)
      raise Failed
    end

    def append_event(event, content, &on_content)
      raise Failed if event.bytesize > MAX_BODY_BYTES
      data = event.each_line.filter_map do |line|
        line.delete_prefix("data:").strip if line.start_with?("data:")
      end.join("\n")
      return false if data.empty?
      return true if data == "[DONE]"
      packet = JSON.parse(data)
      raise Failed if packet["error"]
      choice = packet.dig("choices", 0)
      return false unless choice
      append_content(content, visible_text(choice.dig("delta", "content")), &on_content)
      finished?(choice["finish_reason"], content)
    end

    def visible_text(value)
      case value
      when String
        value
      when Array
        value.map { |part| visible_text(part) }.join
      when Hash
        type = value["type"] || value[:type]
        text = value["text"] || value[:text]
        %w[text output_text].include?(type) && text.is_a?(String) ? text : ""
      else
        ""
      end
    end

    def append_content(content, fragment)
      return if fragment.empty?
      raise Failed if content.bytesize + fragment.bytesize > MAX_BODY_BYTES
      yield if content.empty? && block_given?
      content << fragment
    end

    def finished?(reason, content)
      raise OutputLimit.new(content) if %w[length max_tokens].include?(reason)
      raise Failed if %w[content_filter error].include?(reason)
      !reason.nil? && reason != ""
    end
  end
end
