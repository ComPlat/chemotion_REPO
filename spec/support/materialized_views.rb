# frozen_string_literal: true

# The publication-search union view SELECTs from its snapshot materialized
# view, which a migration may create WITH NO DATA. A
# never-refreshed MV raises "materialized view ... has not been populated" on
# SELECT, so populate them once up front (production keeps them fresh via a cron
# job). This support file loads after database_cleaner.rb, so it runs after the
# initial truncation. Per-example data rolls back with the surrounding
# transaction; the MVs stay populated -- hence queryable -- for the whole run.
RSpec.configure do |config|
  config.before(:suite) do
    ActiveRecord::Base.connection.execute('REFRESH MATERIALIZED VIEW mv_publication_search_snapshot')
  end
end
