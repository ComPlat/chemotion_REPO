# frozen_string_literal: true

# Threads per process.
#
# Keep this in step with the ActiveRecord pool in config/database.yml: a request
# checks out one connection, so RAILS_MAX_THREADS above the pool size trades a
# slow request for ActiveRecord::ConnectionTimeoutError. The shipped pool is 5.
# The pool is per process, so adding workers below does not require raising it.
max_threads = Integer(ENV.fetch('RAILS_MAX_THREADS', 5))
min_threads = Integer(ENV.fetch('RAILS_MIN_THREADS', max_threads))
threads min_threads, max_threads

port Integer(ENV.fetch('PORT', 3000))

rails_env = ENV.fetch('RAILS_ENV', 'development')
environment rails_env

# Worker processes.
#
# Incident 2026-09-07: a crawler issued five concurrent deep-pagination requests
# to /api/v1/public/reactions. Puma was running 5 threads in a *single* process,
# so those five requests were the entire pool and the app answered nothing at all
# for 299 seconds -- including the local `GET /about` healthcheck -- until Docker
# marked the eln service unhealthy.
#
# Running more than one worker means a saturated process no longer speaks for the
# whole app: the other worker keeps accepting on the shared listener, so the
# healthcheck and ordinary traffic still get served while one worker is stuck.
# This is a probabilistic improvement rather than a reservation -- Puma has no way
# to keep a thread aside for the healthcheck -- and it is deliberately the third
# line of defence, behind the query fix and the rate limiter.
#
# Clustered mode costs one more full Rails process. preload_app! makes the fork
# copy-on-write so the real increase is well under 2x, but on a memory-capped
# container check the headroom before raising this. WEB_CONCURRENCY=0 restores
# the previous single-process behaviour exactly.
#
# Development and test stay single-process: clustered mode does not reload code.
default_workers = %w[production staging].include?(rails_env) ? 2 : 0
worker_count = Integer(ENV.fetch('WEB_CONCURRENCY', default_workers))

if worker_count.positive?
  workers worker_count

  # Mandatory here, not an optimisation. config/initializers/delayed_job_config.rb
  # destroys and recreates every recurring job at boot and documents itself as not
  # idempotent. Preloading runs the initializers once in the master before forking;
  # without it each worker would race the others to delete and reschedule the same
  # delayed_jobs rows.
  preload_app!

  # Recycle a worker that stops checking in. This catches a process wedged inside
  # Ruby -- it would NOT have caught the 2026-09-07 freeze, where the threads were
  # blocked on the database and the heartbeat kept running because the GVL was
  # released. Generous, since some publication and import requests are genuinely
  # slow.
  worker_timeout Integer(ENV.fetch('PUMA_WORKER_TIMEOUT', 90))

  # Ruby cannot share a socket across a fork: drop the pool in the master, then
  # reconnect inside each worker.
  before_fork do
    ActiveRecord::Base.connection_pool.disconnect! if defined?(ActiveRecord::Base)
  end

  on_worker_boot do
    ActiveRecord::Base.establish_connection if defined?(ActiveRecord::Base)
  end
end

# Allow puma to be restarted by `rails restart` command.
plugin :tmp_restart
