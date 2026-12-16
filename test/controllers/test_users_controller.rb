require_relative '../test_case'

class TestUsersController < TestCase
  def before_suite
    # Create a bunch of test users
    @@usernames = %w(fred goerge henry ben mark matt charlie)

    # Create them again
    @@users = @@usernames.map do |username|
      User.new(username: username, email: "#{username}@example.org", password: "pass_word").save
    end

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
    users = MultiJson.load(last_response.body)
    assert users.any? {|u| u["username"].eql?("fred")}
    assert users.length >= @@usernames.length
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
    # `email` is only serialized for an administrator or the record's owner,
    # and this read is anonymous.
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
    assert_equal 404, last_response.status
    post "/users/reset_password", {username: 'badusername', email: "#{username}@example.org", token: 'badtoken'}
    post "/users/create_reset_password_token", {username: username, email: "#{username}@example.org"}
    assert_equal 204, last_response.status
    user = User.find(username).include(User.attributes).first
    refute_nil user.resetToken
    post "/users/reset_password", {username: username, email: "#{username}@example.org", token: 'badtoken'}
    assert_equal 401, last_response.status
    post "/users/reset_password", {username: 'badusername', email: "#{username}@example.org", token: 'badtoken'}
    assert_equal 404, last_response.status
    post "/users/reset_password", {username: username, token: user.resetToken}
    assert_equal 404, last_response.status
    post "/users/reset_password", {email: "#{username}@example.org", token: user.resetToken}
    assert_equal 404, last_response.status
    post "/users/reset_password", {username: username, email: "badexampe@example.org", token: user.resetToken}
    assert_equal 404, last_response.status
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

  def test_reset_password_returns_own_email
    username = 'resetownemail'
    %w[resetownemail resetcaller].each { |u| User.find(u).first&.delete }
    User.new(username: username, email: "#{username}@example.org", password: 'resetme').save
    requester = User.new(username: 'resetcaller', email: 'resetcaller@example.org', password: 'resetme').save

    with_settings(enable_security: true) do
      post "/users/create_reset_password_token", {username: username, email: "#{username}@example.org", apikey: requester.apikey}
      assert_equal 204, last_response.status
      token = User.find(username).include(User.attributes).first.resetToken

      # The caller's API key belongs to someone else; the accepted token is what
      # identifies the user, so the response must still carry their own email.
      post "/users/reset_password", {username: username, email: "#{username}@example.org", token: token, apikey: requester.apikey}
      assert_equal 200, last_response.status
      assert_equal "#{username}@example.org", MultiJson.load(last_response.body)["email"]
    end
  ensure
    %w[resetownemail resetcaller].each { |u| User.find(u).first&.delete }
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
  def _create_admin_user(apikey: nil)
    user = {email: "#{@@username}@example.org", password: "pass_the_word", role: ['ADMINISTRATOR']}
    LinkedData::Models::User.find(@@username).first&.delete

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
  private

  def _delete_user(username)
    LinkedData::Models::User.find(@@username).first&.delete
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
