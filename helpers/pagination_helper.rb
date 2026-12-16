require 'sinatra/base'

module Sinatra
  module Helpers
    module PaginationHelper
      MAX_PAGE_SIZE = 5_000

      ##
      # Check the request params to get page and pagesize, both are returned
      def page_params(params=nil)
        params ||= @params
        page = params["page"]     || 1
        size = params["pagesize"] || 50
        begin
          page = Integer(page)
          size = Integer(size)
        rescue
          error 400, "Page number and page size must be integers. Page number is #{page} and page size is #{size}."
        end
        # Search has always served page <= 1 as the first page; SPARQL-backed routes
        # built a negative OFFSET from it and failed with a 500. Treat it as page 1.
        page = 1 if page < 1
        error 400, "Page size must not be negative. Page size in request is #{size}" if size < 0
        raise error 400, "Page size limit is #{MAX_PAGE_SIZE}. Page size in request is #{size}" if size > MAX_PAGE_SIZE
        return page, size
      end

      ##
      # Calculate the offset and limit based on page and pagesize, both are returned
      def offset_and_limit(page, pagesize)
        offset = page * pagesize - pagesize
        return offset, pagesize
      end

      ##
      # Return a page object given the total potential results for a call and an array
      def page_object(array, total_result_count = 0)
        page, size = page_params
        page_obj = LinkedData::Models::Page.new(page, size, total_result_count, array)
        page_obj
      end
    end
  end
end

helpers Sinatra::Helpers::PaginationHelper
