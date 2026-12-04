# App-wide translations of library exceptions into HTTP statuses.
#
# A Sinatra `error` block runs inside the app, before Sinatra decides whether to
# re-raise (raise_errors) or answer with its catch-all 500, so it applies in
# every environment. A Rack middleware that rescues around the app only sees the
# exception when raise_errors is on (test and development), which is why
# LinkedData::Security::AccessDenied never fired in production.

# The gem's save/delete-time write check (Base#write_permission_check) refused
# the write. Routes should still call check_write_access before doing any work;
# this covers the ones that rely on the gem's check alone.
error LinkedData::Security::WriteAccessDeniedError do
  error 403, "Access denied for this resource"
end
