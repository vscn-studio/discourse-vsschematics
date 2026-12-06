# frozen_string_literal: true

require "net/http"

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

    def complete(instructions, messages)
      if @community
        prompt = ::DiscourseAi::Completions::Prompt.new(instructions, messages: messages)
        max_tokens = @community.max_output_tokens.to_i
        max_tokens = max_tokens.positive? ? [max_tokens, 4096].min : 4096
        ::DiscourseAi::Completions::Llm.proxy(@community).generate(
          prompt,
          user: @user,
          max_tokens: max_tokens,
          feature_name: "vsschematics_ai"
        )
      else
        chat = [{ role: "system", content: instructions }]
        messages.each do |m|
          chat << { role: m[:type] == :model ? "assistant" : "user", content: m[:content] }
        end
        custom_completion(chat)
      end
    rescue TimedOut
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

    def custom_completion(messages)
      detector = ::FinalDestination::SSRFDetector
      ips = detector.lookup_and_filter_ips(@uri.hostname, timeout: 5)
      # Site-wide trusted internal hosts are for administrators' integrations.
      # A member-supplied endpoint must resolve to a public address even on those hosts.
      ip = ips.find { |address| detector.ip_allowed?(address) } || raise(Failed)
      http = ::FinalDestination::HTTP.new(@uri.hostname, @uri.port, nil)
      http.ipaddr = ip
      http.use_ssl = true
      http.open_timeout = 8
      http.read_timeout = 6.minutes.to_i
      http.write_timeout = 10
      request = Net::HTTP::Post.new(@uri.request_uri, "Content-Type" => "application/json")
      request["Authorization"] = "Bearer #{@key}" unless @key.empty?
      request.body = JSON.generate(model: @model, messages: messages, max_tokens: 4096)
      body = +""
      http.start do |connection|
        connection.request(request) do |response|
          raise TimedOut if %w[408 504 524].include?(response.code)
          raise Failed unless response.is_a?(Net::HTTPSuccess)
          response.read_body do |chunk|
            raise Failed if body.bytesize + chunk.bytesize > 512 * 1024
            body << chunk
          end
        end
      end
      JSON.parse(body).dig("choices", 0, "message", "content")
    end
  end
end
