require 'sinatra/base'

module Sinatra
  module Helpers
    module UsersHelper
      USER_SEARCH_FIELDS = %i[username email firstName lastName].freeze
      DEFAULT_USER_SEARCH_FIELDS = %i[username].freeze
      ALL_USER_SEARCH_FIELDS = 'all'.freeze
      # Self-registration is open, so holding a valid API Key is not a privilege
      # signal. Searching by name is administrator-only. Anyone can search by
      # email, but only administrators match part of an address; everyone else
      # needs the full address (see `exact_email_search?`).
      # See ncbo/bioportal-project#337.
      ADMIN_ONLY_USER_SEARCH_FIELDS = %i[firstName lastName].freeze

      # Characters with a meaning in a SPARQL (XPath) regular expression, and
      # the characters that would end or break the quoted string Goo puts the
      # pattern in.
      REGEX_SPECIAL_CHARACTERS = /[\\.?*+(){}\[\]^$|]/.freeze
      SPARQL_STRING_ESCAPES = { '\\' => '\\\\', '"' => '\\"', "\n" => '\\n', "\r" => '\\r' }.freeze

      def get_users
        attributes, page, size, order_by, _ = settings_params(LinkedData::Models::User)
        query = User.where.include(attributes)

        if params['search']
          error 400, 'The search parameter must be a single value' unless params['search'].is_a?(String)
          query = query.filter(user_search_filter(params['search']))
        end

        query = query.order_by(order_by || { username: :asc })
        query = query.page(page, size)

        query.all
      end

      def user_search_filter(term)
        field, *remaining_fields = user_search_fields
        filter = user_field_filter(field, term)
        remaining_fields.each do |search_field|
          filter = filter.or(user_field_filter(search_field, term))
        end
        filter
      end

      ##
      # Goo matches with REGEX(STR(?field), "<pattern>", "i") and puts the
      # pattern in the quoted string as given, so it is escaped for that string
      # here. Matching is case-insensitive either way.
      def user_field_filter(field, term)
        pattern = exact_email_search?(field) ? "^#{regex_literal(term.strip)}$" : term
        Goo::Filter.new(field).regex(sparql_string_escape(pattern))
      end

      ##
      # `email` is only serialized for administrators and the account's owner,
      # so for anyone else a partial match would be a way around that: it lists
      # everyone at an institution, or recovers an address one character at a
      # time. Everyone else can find a user by their full address only, which
      # tells them the username and nothing they didn't already know.
      def exact_email_search?(field)
        field == :email && !current_user.admin?
      end

      def regex_literal(text)
        text.gsub(REGEX_SPECIAL_CHARACTERS) { |character| "\\#{character}" }
      end

      def sparql_string_escape(text)
        text.gsub(/[\\"\n\r]/, SPARQL_STRING_ESCAPES)
      end

      def user_search_fields
        fields = requested_user_search_fields
        return DEFAULT_USER_SEARCH_FIELDS if fields.empty?

        validate_all_user_search_fields!(fields)
        return authorize_user_search_fields!(USER_SEARCH_FIELDS) if fields == [ALL_USER_SEARCH_FIELDS]

        fields = fields.map(&:to_sym)
        validate_known_user_search_fields!(fields)

        authorize_user_search_fields!(fields)
      end

      def authorize_user_search_fields!(fields)
        restricted = fields & ADMIN_ONLY_USER_SEARCH_FIELDS
        return fields if restricted.empty? || current_user.admin?

        error 403, "Searching users by #{restricted.join(', ')} is restricted to administrators. " \
                   "Allowed fields: #{(USER_SEARCH_FIELDS - ADMIN_ONLY_USER_SEARCH_FIELDS).join(', ')}"
      end

      def requested_user_search_fields
        params['search_fields'].to_s.split(',').map(&:strip).reject(&:empty?)
      end

      def validate_all_user_search_fields!(fields)
        return unless fields.include?(ALL_USER_SEARCH_FIELDS) && fields != [ALL_USER_SEARCH_FIELDS]

        error_message = "Unsupported search_fields: #{params['search_fields']}. "
        error_message += 'Use all by itself or list individual fields'
        error 400, error_message
      end

      def validate_known_user_search_fields!(fields)
        unknown_fields = fields - USER_SEARCH_FIELDS
        return if unknown_fields.empty?

        unsupported_fields = unknown_fields.join(', ')
        allowed_fields = USER_SEARCH_FIELDS.join(', ')
        error 400, "Unsupported search_fields: #{unsupported_fields}. Allowed fields: #{allowed_fields}"
      end

      def filter_for_user_onts(obj)
        return obj unless obj.is_a?(Enumerable)
        return obj unless env['REMOTE_USER']
        return obj if env['REMOTE_USER'].customOntology.empty?
        return obj if params['ignore_custom_ontologies']

        user = env['REMOTE_USER']

        if obj.first.is_a?(LinkedData::Models::Ontology)
          obj = obj.select { |o| user.custom_ontology_id_set.include?(o.id.to_s) }
        end

        obj
      end

      def send_reset_token(email, username)
        user = LinkedData::Models::User.where(email: email, username: username).include(LinkedData::Models::User.attributes).first
        # Return nil (caller replies 204) so the response doesn't reveal whether the email/username pair exists
        return nil unless user
        reset_token = token(36)
        user.resetToken = reset_token
        user.resetTokenExpireTime = Time.now.to_i + 1.hours.to_i

        user.save(override_security: true)
        LinkedData::Utils::Notifications.reset_password(user, reset_token)
        user
      end

      def token(len)
        chars = ('a'..'z').to_a + ('A'..'Z').to_a + ('1'..'9').to_a
        token = ''
        1.upto(len) { |i| token << chars[rand(chars.size - 1)] }
        token
      end

      def reset_password(email, username, token)
        user = LinkedData::Models::User.where(email: email, username: username).include(User.goo_attrs_to_load(includes_param) + [:resetToken, :passwordHash, :resetTokenExpireTime]).first

        # Same 401 as a bad token, so the response doesn't reveal whether the email/username pair exists
        return [nil, false] unless user

        user.show_apikey = true
        token_accepted = token.eql?(user.resetToken)
        if token_accepted
          error 401, 'Invalid password reset token' if user.resetTokenExpireTime.nil?
          error 401, 'The password reset token expired' if user.resetTokenExpireTime < Time.now.to_i
          user.resetToken = nil
          user.resetTokenExpireTime = nil
          user.save(override_security: true) if user.valid?
          user.show_apikey = true
        end

        [user, token_accepted]
      end

      def oauth_authenticate(params)
        access_token = params['access_token']
        provider = params['token_provider']
        user = LinkedData::Models::User.oauth_authenticate(access_token, provider)
        error 401, 'Access token invalid' if user.nil?
        user
      end

      def login_password_authenticate(params)
        user_id       = params['user']
        user_password = params['password']
        user = User.find(user_id).include(User.goo_attrs_to_load(includes_param) + [:passwordHash]).first
        authenticated = false
        authenticated = user.authenticate(user_password) unless user.nil?
        error 401, 'Username/password combination invalid' unless authenticated

        user
      end
    end
  end
end

helpers Sinatra::Helpers::UsersHelper
