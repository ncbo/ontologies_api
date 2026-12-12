require_relative '../test_case'

class TestUsersController < TestCase
  def before_suite
    # Create a bunch of test users
    @@usernames = %w(fred goerge henry ben mark matt charlie)

    # Create them again
    @@users = @@usernames.map do |username|
      User.new(username: username, email: "#{username}@example.org", password: "pass_word").save
    end

    search_users = [
      { username: 'username_marker_account', email: 'search@example.org', firstName: 'Username', lastName: 'Search' },
      { username: 'email_account', email: 'mailmarker@example.org', firstName: 'Email', lastName: 'Search' },
      { username: 'first_name_account', email: 'search@example.org', firstName: 'given_marker', lastName: 'Search' },
      { username: 'last_name_account', email: 'search@example.org', firstName: 'Last', lastName: 'family_marker' }
    ]

    @@users.concat(search_users.map do |user_params|
      User.new(user_params.merge(password: 'pass_word')).save
    end)

    # Test data
    @@username = "test_user"
  end

  def self._delete_users
    @@usernames.each do |username|
      user = User.find(username).first
      user.delete unless user.nil?
    end
  end

  def test_admin_creation
    existent_user = @@users.first #no admin

    refute _create_admin_user(apikey: existent_user.apikey), "A no admin user can't create an admin user or update it to an admin"

    existent_user = self.class.make_admin(existent_user)
    assert _create_admin_user(apikey: existent_user.apikey), "Admin can create an admin user or update it to be an admin"
    self.class.reset_to_not_admin(existent_user)
    _delete_user(@@username)
  end

  def test_all_users
    get '/users'
    assert last_response.ok?
    users_page = MultiJson.load(last_response.body)
    users = users_page["collection"]
    assert_equal 1, users_page["page"]
    assert users.any? {|u| u["username"].eql?("fred")}
    assert users_page["totalCount"] >= @@usernames.length
  end

  def test_all_users_pagination
    get '/users?pagesize=2'
    assert last_response.ok?
    users_page = MultiJson.load(last_response.body)
    assert_equal 1, users_page["page"]
    assert_equal 2, users_page["collection"].length
    assert_equal 2, users_page["nextPage"]
  end

  def test_all_users_include_all_is_paged
    get '/users?include=all&pagesize=2'
    assert last_response.ok?
    users_page = MultiJson.load(last_response.body)
    assert_equal 1, users_page["page"]
    assert_equal 2, users_page["collection"].length
    assert users_page["collection"].all? { |u| u.key?("created") }
  end

  def test_search_users_by_username
    users_page = search_users('username_marker')
    usernames = users_page['collection'].map { |user| user['username'] }

    assert_equal ['username_marker_account'], usernames
    assert_equal 1, users_page['totalCount']
    assert_equal 1, users_page['pageCount']
  end

  def test_search_users_defaults_to_username_only
    users_page = search_users('mailmarker')

    assert_equal [], users_page['collection']
    assert_equal 0, users_page['totalCount']
    assert_equal 0, users_page['pageCount']
  end

  # Searching anything but `username` is administrator-only, so these now run
  # with an admin key. See ncbo/bioportal-project#337.
  def test_search_users_by_email
    as_admin do |apikey|
      users_page = search_users('mailmarker', search_fields: 'all', apikey: apikey)
      usernames = users_page['collection'].map { |user| user['username'] }

      assert_equal ['email_account'], usernames
      assert_equal 1, users_page['totalCount']
      assert_equal 1, users_page['pageCount']
    end
  end

  def test_search_users_by_first_name
    as_admin do |apikey|
      users_page = search_users('given_marker', search_fields: 'all', apikey: apikey)
      usernames = users_page['collection'].map { |user| user['username'] }

      assert_equal ['first_name_account'], usernames
      assert_equal 1, users_page['totalCount']
      assert_equal 1, users_page['pageCount']
    end
  end

  def test_search_users_by_last_name
    as_admin do |apikey|
      users_page = search_users('family_marker', search_fields: 'all', apikey: apikey)
      usernames = users_page['collection'].map { |user| user['username'] }

      assert_equal ['last_name_account'], usernames
      assert_equal 1, users_page['totalCount']
      assert_equal 1, users_page['pageCount']
    end
  end

  def test_search_users_no_match
    as_admin do |apikey|
      users_page = search_users('not_a_search_match', search_fields: 'all', apikey: apikey)

      assert_equal [], users_page['collection']
      assert_equal 0, users_page['totalCount']
      assert_equal 0, users_page['pageCount']
    end
  end

  def test_search_users_rejects_repeated_search_parameter
    get '/users?search[]=mailmarker@example.org&search[]=username_marker&search_fields=email'

    assert_equal 400, last_response.status
  end

  def test_search_users_rejects_all_with_other_fields
    as_admin do |apikey|
      get '/users', search: 'mailmarker', search_fields: 'all,email', apikey: apikey

      assert_equal 400, last_response.status
    end
  end

  # A non-admin can find a user by their full email address, e.g. to add them as
  # an ontology administrator, but the address itself stays hidden.
  def test_search_users_by_exact_email_for_non_admin
    with_settings(enable_security: true) do
      users_page = search_users('MailMarker@Example.org', search_fields: 'email', apikey: @@users.first.apikey)

      assert_equal ['email_account'], users_page['collection'].map { |user| user['username'] }
      refute_includes users_page['collection'].first, 'email'
    end
  end

  # A partial match would list every user at an institution, or recover a
  # hidden address one character at a time. Regex syntax is matched literally.
  def test_search_users_by_partial_email_finds_nothing_for_non_admin
    with_settings(enable_security: true) do
      ['mailmarker', 'example.org', 'mailmarker@example.or', 'ailmarker@example.org',
       '^mail', '.*@example.org', 'mailmarker@example\.org'].each do |term|
        users_page = search_users(term, search_fields: 'email', apikey: @@users.first.apikey)

        assert_empty users_page['collection'], "#{term} matched part of an email address"
      end
    end
  end

  # The account picker sends both fields: part of a username, or a full address.
  def test_search_users_by_username_or_exact_email_for_non_admin
    with_settings(enable_security: true) do
      apikey = @@users.first.apikey
      by_username = search_users('username_marker', search_fields: 'username,email', apikey: apikey)
      by_email = search_users('mailmarker@example.org', search_fields: 'username,email', apikey: apikey)

      assert_equal ['username_marker_account'], by_username['collection'].map { |user| user['username'] }
      assert_equal ['email_account'], by_email['collection'].map { |user| user['username'] }
    end
  end

  def test_search_users_by_partial_email_for_admin
    as_admin do |apikey|
      users_page = search_users('MAILMARKER', search_fields: 'email', apikey: apikey)

      assert_equal ['email_account'], users_page['collection'].map { |user| user['username'] }
    end
  end

  # The term is placed in a quoted string in the SPARQL query, so quotes and
  # backslashes in it must neither break the query nor widen the match.
  def test_search_users_term_with_quotes_and_backslashes
    # Username and name search is still a regex for everyone, so only quotes here
    as_admin do |apikey|
      ['"', 'mail"marker'].each do |term|
        users_page = search_users(term, search_fields: 'all', apikey: apikey)

        assert_empty users_page['collection'], "admin search for #{term} matched users"
      end
    end

    # A full-address search is literal, whatever the term contains
    with_settings(enable_security: true) do
      ['"', '\\', 'mailmarker@example.org\\', '") || true || REGEX("x', 'x" || true || "'].each do |term|
        users_page = search_users(term, search_fields: 'email', apikey: @@users.first.apikey)

        assert_empty users_page['collection'], "search for #{term} matched users"
      end
    end
  end

  def test_search_users_all_fields_forbidden_for_non_admin
    with_settings(enable_security: true) do
      get '/users', search: 'mailmarker', search_fields: 'all', apikey: @@users.first.apikey

      assert_equal 403, last_response.status
    end
  end

  def test_search_users_personal_fields_forbidden_for_anonymous
    get '/users', search: 'mailmarker', search_fields: 'firstName,lastName'

    assert_equal 403, last_response.status
  end

  # The default (`username`-only) search stays open to every caller.
  def test_search_users_by_username_allowed_for_non_admin
    with_settings(enable_security: true) do
      users_page = search_users('username_marker', apikey: @@users.first.apikey)

      assert_equal ['username_marker_account'],
                   users_page['collection'].map { |user| user['username'] }
    end
  end

  def test_single_user
    user = 'fred'
    get "/users/#{user}"
    assert last_response.ok?

    assert_equal "fred", MultiJson.load(last_response.body)["username"]
  end

  def test_create_new_user
    user = {email: "#{@@username}@example.org", password: "pass_the_word"}
    put "/users/#{@@username}", MultiJson.dump(user), "CONTENT_TYPE" => "application/json"
    assert last_response.status == 201
    created_user = MultiJson.load(last_response.body)
    assert created_user["username"].eql?(@@username)

    get "/users/#{@@username}"
    assert last_response.ok?
    assert MultiJson.load(last_response.body)["username"].eql?(@@username)

    _delete_user(created_user["username"])

    post "/users", MultiJson.dump(user.merge(username: @@username)), "CONTENT_TYPE" => "application/json"
    assert last_response.status == 201
    assert MultiJson.load(last_response.body)["username"].eql?(@@username)

    get "/users/#{@@username}"
    assert last_response.ok?
    created_user = MultiJson.load(last_response.body)
    assert created_user["username"].eql?(@@username)
    # `email` is only serialized for an administrator or the record's owner, and
    # this read is anonymous. See ncbo/bioportal-project#337 and
    # test_users_email_privacy_controller.rb.
    refute_includes created_user, "email"
  end

  def test_reset_password
    username = 'resetpswd'
    user = {email: "#{username}@example.org", password: "resetme"}
    put "/users/#{username}", MultiJson.dump(user), "CONTENT_TYPE" => "application/json"
    assert last_response.status == 201
    user = User.find(username).include(User.attributes).first
    assert_nil user.resetToken
    post "/users/create_reset_password_token", {username: username, email: "bademail@example.org"}
    user = User.find(username).include(User.attributes).first
    assert_nil user.resetToken
    # Unknown email/username pair gets the same response as a known one
    assert_equal 204, last_response.status
    post "/users/create_reset_password_token", {username: 'badusername', email: "#{username}@example.org"}
    assert_equal 204, last_response.status
    post "/users/reset_password", {username: 'badusername', email: "#{username}@example.org", token: 'badtoken'}
    assert_equal 401, last_response.status
    post "/users/create_reset_password_token", {username: username, email: "#{username}@example.org"}
    assert_equal 204, last_response.status
    user = User.find(username).include(User.attributes).first
    refute_nil user.resetToken
    post "/users/reset_password", {username: username, email: "#{username}@example.org", token: 'badtoken'}
    assert_equal 401, last_response.status
    bad_token_body = last_response.body
    post "/users/reset_password", {username: 'badusername', email: "#{username}@example.org", token: 'badtoken'}
    assert_equal 401, last_response.status
    assert_equal bad_token_body, last_response.body
    post "/users/reset_password", {username: username, token: user.resetToken}
    assert_equal 401, last_response.status
    post "/users/reset_password", {email: "#{username}@example.org", token: user.resetToken}
    assert_equal 401, last_response.status
    post "/users/reset_password", {username: username, email: "badexampe@example.org", token: user.resetToken}
    assert_equal 401, last_response.status
    post "/users/reset_password", {username: username, email: "#{username}@example.org", token: user.resetToken}
    assert_equal 200, last_response.status
    assert_equal "#{username}@example.org", MultiJson.load(last_response.body)["email"]
    user = User.find(username).include(User.attributes).first
    assert_nil user.resetToken
  end

  def test_reset_password_expired_token
    username = 'resetexpired'
    user = {email: "#{username}@example.org", password: "resetme"}
    put "/users/#{username}", MultiJson.dump(user), "CONTENT_TYPE" => "application/json"
    assert last_response.status == 201
    post "/users/create_reset_password_token", {username: username, email: "#{username}@example.org"}
    assert_equal 204, last_response.status
    user = User.find(username).include(User.attributes).first
    user.resetTokenExpireTime = Time.now.to_i - 2.hours.to_i
    user.save
    post "/users/reset_password", {username: username, email: "#{username}@example.org", token: user.resetToken}
    assert_equal 401, last_response.status
  end

  def test_create_new_invalid_user
    put "/users/totally_new_user"
    assert last_response.status == 422
  end

  def test_no_duplicate_user
    put "/users/fred"
    assert last_response.status == 409
  end

  def test_update_patch_user
    add_first_name = {firstName: "Fred"}
    patch "/users/fred", MultiJson.dump(add_first_name), "CONTENT_TYPE" => "application/json"
    assert last_response.status == 204

    get "/users/fred?include=all"
    fred = MultiJson.load(last_response.body)
    assert fred["firstName"].eql?("Fred")
  end

  def test_delete_user
    with_settings(enable_security: true) do
      delete "/users/ben?apikey=#{@@users.first.apikey}"
      assert_equal 403,  last_response.status

      self.class.make_admin(@@users.first)
      delete "/users/ben?apikey=#{@@users.first.apikey}"
      assert_equal 204,  last_response.status
    end

    @@usernames.delete("ben")
    # Security is back at baseline (off) here, so the role reset's save is allowed.
    self.class.reset_to_not_admin(@@users.first)

    get "/users/ben"
    assert_equal 404, last_response.status
  end

  def test_user_not_found
    get "/users/this_user_definitely_does_not_exist"
    assert last_response.status == 404
  end

  def test_authentication
    post "/users/authenticate", {user: @@usernames.first, password: "pass_word"}
    assert last_response.ok?
    user = MultiJson.load(last_response.body)
    assert user["username"].eql?(@@usernames.first)
  end

  def test_oauth_authentication
    fake_responses = {
      github: {
        id: 123456789,
        login: 'github_user',
        email: 'github_user@example.com',
        name: 'GitHub User',
        avatar_url: 'https://avatars.githubusercontent.com/u/123456789'
      },
      google: {
        sub: 'google_user_id',
        email: 'google_user@example.com',
        name: 'Google User',
        given_name: 'Google',
        family_name: 'User',
        picture: 'https://lh3.googleusercontent.com/a-/user-profile-image-url'
      },
      orcid: {
        orcid: '0000-0002-1825-0097',
        email: 'orcid_user@example.com',
        name: {
          "family-name": 'ORCID',
          "given-names": 'User'
        }
      }
    }

    fake_responses.each do |provider, data|
      WebMock.stub_request(:get, LinkedData::Models::User.oauth_providers[provider][:link])
             .to_return(status: 200, body: data.to_json, headers: { 'Content-Type' => 'application/json' })
      post "/users/authenticate", {access_token:'jkooko', token_provider: provider.to_s}
      assert last_response.ok?
      user = MultiJson.load(last_response.body)
      assert data[:email], user["email"]
    end
  end

  def test_hide_sensitive_data
    user = @@users[0]
    reset_token = "reset_password_token"
    user.resetToken = reset_token
    user.save
    username = user.username
    get "/users/#{username}?display=resetToken,passwordHash"
    assert last_response.ok?
    refute_includes MultiJson.load(last_response.body), 'resetToken', "resetToken should NOT be included in the response"
    refute_includes MultiJson.load(last_response.body), 'passwordHash', "passwordHash should NOT be included in the response"
  end

  private

  def _delete_user(username)
    LinkedData::Models::User.find(@@username).first&.delete
  end

  def search_users(term, search_fields: nil, apikey: nil)
    query_params = { search: term, pagesize: 100 }
    query_params[:search_fields] = search_fields if search_fields
    query_params[:apikey] = apikey if apikey

    get '/users', query_params
    assert last_response.ok?
    MultiJson.load(last_response.body)
  end

  ##
  # Promote a throwaway user to administrator, yield its API Key, then demote it.
  # The demotion has to happen with security back at its baseline (off), so the
  # role change is not itself blocked by access control.
  def as_admin
    user = @@users.last
    self.class.make_admin(user)
    yield user.apikey
  ensure
    self.class.reset_to_not_admin(user)
  end

  def _create_admin_user(apikey: nil)
    user = {email: "#{@@username}@example.org", password: "pass_the_word", role: ['ADMINISTRATOR']}
    _delete_user(@@username)

    put "/users/#{@@username}", MultiJson.dump(user), "CONTENT_TYPE" => "application/json", "Authorization" => "apikey token=#{apikey}"
    assert last_response.status == 201
    created_user = MultiJson.load(last_response.body)
    assert created_user["username"].eql?(@@username)

    get "/users/#{@@username}?apikey=#{apikey}"
    assert last_response.ok?
    user = MultiJson.load(last_response.body)
    assert user["username"].eql?(@@username)

    return true if user["role"].eql?(['ADMINISTRATOR'])

    patch "/users/#{@@username}", MultiJson.dump(role: ['ADMINISTRATOR']), "CONTENT_TYPE" => "application/json", "Authorization" => "apikey token=#{apikey}"
    assert last_response.status == 204

    get "/users/#{@@username}?apikey=#{apikey}"
    assert last_response.ok?
    user = MultiJson.load(last_response.body)
    assert user["username"].eql?(@@username)

    true if user["role"].eql?(['ADMINISTRATOR'])
  end
end
