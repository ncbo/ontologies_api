module Rack
  # Answers the two files that crawlers and browsers fetch on their own,
  # /robots.txt and /favicon.ico, without an API key.
  #
  # Mounted before LinkedData::Security::Authorization: without it both get the
  # 401 JSON error, and a 4xx robots.txt tells crawlers there are no
  # restrictions (RFC 9309). The API has no icon, so /favicon.ico gets an empty
  # 204 that browsers can cache instead of asking again.
  #
  # These are defaults. A portal that wants its own icon or crawler policy can
  # answer the path in its reverse proxy (e.g. nginx `location = /favicon.ico`),
  # which takes precedence because the request never reaches the app.
  #
  # Only GET and HEAD are answered; the query string is ignored. Anything else
  # passes through to the application unchanged.
  class CrawlerFiles
    ROBOTS_TXT = <<~ROBOTS.freeze
      User-agent: *
      Allow: /documentation
      Disallow: /
    ROBOTS

    CACHE_CONTROL = 'public, max-age=86400'.freeze

    def initialize(app)
      @app = app
    end

    def call(env)
      return @app.call(env) unless %w[GET HEAD].include?(env['REQUEST_METHOD'])

      case env['PATH_INFO']
      when '/robots.txt'
        body = env['REQUEST_METHOD'] == 'HEAD' ? [] : [ROBOTS_TXT]
        [200, {
          'content-type' => 'text/plain; charset=utf-8',
          'content-length' => ROBOTS_TXT.bytesize.to_s,
          'cache-control' => CACHE_CONTROL
        }, body]
      when '/favicon.ico'
        [204, { 'cache-control' => CACHE_CONTROL }, []]
      else
        @app.call(env)
      end
    end
  end
end
