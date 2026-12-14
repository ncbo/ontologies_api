require_relative '../test_case'

# /robots.txt and /favicon.ico are answered by Rack::CrawlerFiles without an
# API key. These run through the whole application with security on, so they
# also check that the middleware sits in front of the authorization middleware.
class TestCrawlerFiles < TestCase

  ROBOTS = "User-agent: *\nAllow: /documentation\nDisallow: /\n".freeze

  def test_robots_txt_without_apikey
    with_settings(enable_security: true) do
      get '/robots.txt'
      assert_equal 200, last_response.status, last_response.body
      assert_equal 'text/plain', last_response.media_type
      assert_equal ROBOTS, last_response.body
      assert_equal ROBOTS.bytesize.to_s, last_response.headers['content-length']
      assert_equal 'public, max-age=86400', last_response.headers['cache-control']
    end
  end

  def test_robots_txt_ignores_query_string
    with_settings(enable_security: true) do
      get '/robots.txt?x=1'
      assert_equal 200, last_response.status
      assert_equal ROBOTS, last_response.body
    end
  end

  def test_robots_txt_head
    with_settings(enable_security: true) do
      head '/robots.txt'
      assert_equal 200, last_response.status
      assert_equal 'text/plain', last_response.media_type
      # (rack-test recomputes content-length from the emptied HEAD body, so
      # the header is checked in the GET test instead.)
      assert_empty last_response.body
    end
  end

  def test_favicon_without_apikey
    with_settings(enable_security: true) do
      %i[get head].each do |verb|
        send(verb, '/favicon.ico')
        assert_equal 204, last_response.status, "#{verb.upcase} /favicon.ico"
        assert_empty last_response.body
        assert_equal 'public, max-age=86400', last_response.headers['cache-control']
      end
    end
  end

  def test_other_requests_still_need_an_apikey
    with_settings(enable_security: true) do
      %w[/ontologies /robots /robots.txt/extra].each do |url|
        get url
        assert_equal 401, last_response.status, "#{url} was served without an API key"
      end

      post '/robots.txt'
      assert_equal 401, last_response.status, 'POST /robots.txt was served without an API key'
    end
  end
end
