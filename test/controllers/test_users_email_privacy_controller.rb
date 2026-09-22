require_relative '../test_case'

# Endpoint-level coverage for ncbo/bioportal-project#337: `GET /users` and
# `GET /users/:username` must not hand out email addresses to callers who are
# neither an administrator nor the owner of the record. Self-registration is
# open, so holding a valid API Key is not a privilege signal - these tests run
# with `enable_security: true` and real API Keys so the middleware resolves an
# actual identity for each request.
class TestUsersEmailPrivacyController < TestCase

  USERNAMES = %w[privacy_owner privacy_other privacy_admin].freeze

  def before_suite
    _delete_privacy_users

    @@privacy_users = USERNAMES.to_h do |username|
      [username, User.new(username: username,
                          email: "#{username}@example.org",
                          password: 'privacy_pass').save]
    end

    self.class.make_admin(@@privacy_users['privacy_admin'])
  end

  def after_suite
    _delete_privacy_users
  end

  def _delete_privacy_users
    USERNAMES.each { |username| User.find(username).first&.delete }
  end

  def owner
    @@privacy_users['privacy_owner']
  end

  def other
    @@privacy_users['privacy_other']
  end

  def admin
    @@privacy_users['privacy_admin']
  end

  ##
  # Fetch the owner's record every way a client can ask for attributes, and
  # yield each parsed body: the default list, an explicit `include=email`, and
  # `display=all`.
  def each_owner_response(apikey: nil)
    ['', '&include=email', '&display=all'].each do |attrs|
      query = "apikey=#{apikey}#{attrs}"
      get "/users/#{owner.username}?#{query}"
      assert last_response.ok?, "#{query}: expected 200, got #{last_response.status}"
      yield MultiJson.load(last_response.body), (attrs.empty? ? 'default' : attrs)
    end
  end

  def test_email_hidden_from_anonymous_caller
    # No API Key at all, so security has to stay off for the request to be served
    # - the point is that the serializer alone withholds the address.
    ['', '&include=email', '&display=all'].each do |attrs|
      get "/users/#{owner.username}?#{attrs.sub('&', '')}"
      assert last_response.ok?
      refute_includes MultiJson.load(last_response.body), 'email',
                      "#{attrs}: anonymous caller must not receive email"
    end
  end

  def test_email_hidden_from_non_admin_non_owner
    with_settings(enable_security: true) do
      each_owner_response(apikey: other.apikey) do |body, path|
        refute_includes body, 'email',
                        "#{path}: a non-admin, non-owner caller must not receive email"
      end
    end
  end

  def test_email_visible_to_owner
    with_settings(enable_security: true) do
      each_owner_response(apikey: owner.apikey) do |body, path|
        assert_equal "#{owner.username}@example.org", body['email'],
                     "#{path}: the owner must receive their own email"
      end
    end
  end

  def test_email_visible_to_admin
    with_settings(enable_security: true) do
      each_owner_response(apikey: admin.apikey) do |body, path|
        assert_equal "#{owner.username}@example.org", body['email'],
                     "#{path}: an administrator must receive any user's email"
      end
    end
  end

  # The enumeration route from the original report: paging `/users` returned a
  # full name and email for every registered account.
  def test_collection_hides_email_from_non_admin
    with_settings(enable_security: true) do
      ['', '&include=email', '&display=all'].each do |attrs|
        get "/users?apikey=#{other.apikey}&pagesize=100#{attrs}"
        assert last_response.ok?
        collection = MultiJson.load(last_response.body)['collection']
        refute_empty collection
        # The caller's own record legitimately carries its email; every other
        # account in the page must not. Match on `@id`, which is present on all
        # three paths - `include=email` alone drops `username`.
        others = collection.reject { |user| user['@id'] == other.id.to_s }
        refute_empty others
        with_email = others.select { |user| user.key?('email') }
        assert_empty with_email,
                     "#{attrs}: /users leaked email for #{with_email.map { |u| u['username'] }}"
      end
    end
  end

  # The Administration Console Users tab runs under an admin key and does need
  # email, so the collection must still carry it for an administrator.
  def test_collection_shows_email_to_admin
    with_settings(enable_security: true) do
      get "/users?apikey=#{admin.apikey}&pagesize=100&include=username,email"
      assert last_response.ok?
      collection = MultiJson.load(last_response.body)['collection']
      owner_entry = collection.find { |user| user['username'] == owner.username }
      refute_nil owner_entry
      assert_equal "#{owner.username}@example.org", owner_entry['email']
    end
  end

  # A non-admin listing must still get the attributes the UI's remote-user picker
  # relies on (`include=username`), unchanged.
  def test_collection_username_include_unaffected
    with_settings(enable_security: true) do
      get "/users?apikey=#{other.apikey}&pagesize=100&include=username"
      assert last_response.ok?
      collection = MultiJson.load(last_response.body)['collection']
      assert_includes collection.map { |user| user['username'] }, owner.username
      assert collection.none? { |user| user.key?('email') }
    end
  end

  # POST /users/authenticate re-points the request's remote user at the user who
  # just authenticated, so the login response the UI stores in its session must
  # still carry that user's own email.
  def test_authenticate_returns_own_email
    with_settings(enable_security: true) do
      post '/users/authenticate',
           { user: owner.username, password: 'privacy_pass', apikey: other.apikey }
      assert last_response.ok?
      assert_equal "#{owner.username}@example.org",
                   MultiJson.load(last_response.body)['email']
    end
  end
end
