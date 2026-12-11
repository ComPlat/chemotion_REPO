# frozen_string_literal: true

# Rewrites v_molecule_archive_delta to filter before it aggregates (issue #414).
#
# v02 joined and aggregated EVERY molecule with any completed publication, then
# discarded all but the in-window rows via `HAVING MAX(published_at)`. Postgres
# cannot push a HAVING on an aggregate below the join/group-by, so every live
# search request paid the full join and per-sample EXISTS for the whole
# completed-publication population. v03 pre-filters to the molecules published
# inside the window first (a cheap CTE on the indexed `publications.published_at`),
# mirroring how v_publication_search_delta filters before its own per-row work.
#
# `MAX(published_at) >= T` and `EXISTS published_at >= T` select the same
# molecules, so dropping the HAVING changes no rows — only how many molecules are
# processed at all. Per-molecule output keeps its full-history semantics
# (`publication_count`, `sample_ids` etc. still aggregate all of that molecule's
# publications).
#
# v03 also carries the 12h delta window, matching the publication search stack
# rebuilt in 20260727120000. Unlike that stack this one needs no coordinated
# cutoff: v_molecule_archive dedups with `NOT EXISTS` against this view rather
# than a second interval literal, so it stays correct at any window and only the
# amount of live work changes. mv_molecule_archive_snapshot holds every completed
# publication and carries no window either, so neither needs a new version.
#
# replace_view (CREATE OR REPLACE VIEW), not update_view: the column list is
# unchanged, so the dependent v_molecule_archive survives without being dropped
# and rebuilt.
#
# NOTE: the window must stay wider than the interval between MV refreshes
# (CRON_CONFIG_REPO_SEARCH_MV, now 05:00/17:00 Europe/Berlin). A molecule that
# ages out of the delta before the next refresh lands is in neither branch and
# disappears from search until it runs.
class SpeedUpMoleculeArchiveDelta < ActiveRecord::Migration[6.1]
  def change
    replace_view :v_molecule_archive_delta, version: 3, revert_to_version: 2
  end
end
