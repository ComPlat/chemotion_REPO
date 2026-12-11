# frozen_string_literal: true

require 'active_job/queue_adapters/delayed_job_adapter'

# Let an ActiveJob opt out of Delayed Job's retries, and decide whether its
# failed row survives.
#
# Delayed Job asks the *payload object* for both:
#
#   # Delayed::Backend::Base
#   payload_object.max_attempts if payload_object.respond_to?(:max_attempts)
#   payload_object.respond_to?(:destroy_failed_jobs?) ? payload_object.destroy_failed_jobs? : ...
#
# With the delayed_job adapter that payload is ActiveJob's JobWrapper, which
# defines neither. So a `max_attempts` declared on an ActiveJob (SubmittingJob
# does) was silently ignored and Delayed Job fell back to
# Delayed::Worker.max_attempts (25) — a failed submission was retried 25 times
# with exponential backoff, re-running a submission that had already written
# part of its publication.
#
# Delegating to the job class makes those declarations effective. Jobs that do
# not define them keep Delayed Job's global defaults.
module ActiveJob
  module QueueAdapters
    class DelayedJobAdapter
      class JobWrapper
        def max_attempts
          delegate_to_job(:max_attempts)
        end

        # NB: JobWrapper now always responds to this, so the fallback must be
        # the global setting — returning nil would read as false and make every
        # ActiveJob keep its failed rows.
        def destroy_failed_jobs?
          value = delegate_to_job(:destroy_failed_jobs?)
          value.nil? ? Delayed::Worker.destroy_failed_jobs : value
        end

        private

        def delegate_to_job(method_name)
          job_class = job_data['job_class'].to_s.safe_constantize
          return nil if job_class.nil?

          job = job_class.new
          job.public_send(method_name) if job.respond_to?(method_name)
        rescue StandardError
          # Never let the retry-policy lookup itself break job execution.
          nil
        end
      end
    end
  end
end
