# frozen_string_literal: true

# Re-points one author at one affiliation across every publication that lists them, as a creator
# or as the contributor.
#
# Both lists move together on purpose. The author is usually their own contributor, and the
# DataCite template renders that block from its own keys -- `contributors['affiliationIds']` when
# `rors` is populated, and the parallel `contributors['affiliations']` strings otherwise
# (app/publish/datacite_metadata_sample.html.erb). Fixing only `creators` therefore published a
# record naming the new affiliation for the author and the old one for the same person a few lines
# down, and kept the superseded id alive in the shared `affiliations` map.
#
# An affiliation row can be wrong long after the fact -- a duplicate of an existing institute was
# created at registration time, or the department was renamed -- and by then the author is baked
# into hundreds of frozen publication blobs. The review UI can fix one publication at a time
# (Repo::ReviewHelpers#save_repo_authors); this is the same edit applied as a sweep.
#
# Two copies of the same blob have to move together:
#   * publications.taggable_data                          -- what the DataCite ERB templates read
#     (Publication#datacite_metadata_xml passes `pub_tag: taggable_data`), so this is the copy the
#     published XML and the OAI-PMH feed are rendered from.
#   * element_tags.taggable_data['publication']            -- what the review UI, the embargo
#     collection metadata (EmbargoCol) and RepoTrackerMetadataService read.
# Leaving one behind gives an element page that disagrees with its own DOI record.
#
# Usage:
#   bundle exec rake 'publications:update_author_affiliation[212,15]'           # dry run, prints the plan
#   bundle exec rake 'publications:update_author_affiliation[212,15,apply]'     # write both blobs
#   bundle exec rake 'publications:update_author_affiliation[212,15,apply,/path/to/record.tsv]'
#
#   DATACITE=1 bundle exec rake 'publications:update_author_affiliation[212,15,apply]'
#     ...and additionally regenerate + re-upload the DataCite document. Opt-in on purpose: without
#     it the task never touches metadata_xml / oai_metadata_xml, so the *public* record still says
#     the old affiliation until a separate DataCite run happens.
#
#   USER_AFFILIATION=add|replace|end_date
#     ...and additionally repoint the author's own user_affiliations row. Also opt-in, and for a
#     reason worth spelling out: the publication blobs are frozen snapshots, but a declined or
#     pending publication can be RESUBMITTED, and resubmission rewrites `creators` from the
#     author's CURRENT affiliations (Publishing#create_publication_tag stores
#     `current_affiliations.map(&:id)`). Without the profile fix, every non-completed publication
#     this sweep touches can silently revert to the old affiliation the next time it goes round.
#
#       add       ensure a live row for (user, affiliation); leave every existing row alone.
#                 CAREFUL: the author then has TWO current affiliations, and the next submission
#                 stamps BOTH ids into its blob.
#       replace   ensure the row, and SOFT-DELETE the rows this sweep superseded.
#       end_date  ensure the row, and set `to = Date.current` on the superseded rows, which drops
#                 them out of User#current_affiliations (`ua.to > now()`) while keeping the history.
#
#     "Superseded" is not a guess: it is the set of affiliation ids this run actually removed from
#     the author's own `creators[].affiliationIds`. If that set is empty -- IDS/LIMIT narrowed the
#     run, or the blobs were already correct -- replace and end_date make no profile change at all.
#
#   FROM_AFFILIATION=1600  treat those ids as superseded regardless of what this run removed.
#     Needed whenever the blob sweep has ALREADY been applied: the blobs are then correct, the run
#     removes nothing, and replace/end_date have nothing to derive the superseded set from. Naming
#     the old id is how you retire it after the fact. Ignored by `add`, which retires nothing, and
#     the target affiliation is never superseded by itself.
#
#   REFRESH_XML=1  regenerate metadata_xml / oai_metadata_xml from the corrected blob and store
#     them, WITHOUT uploading. The OAI-PMH feed serves oai_metadata_xml from the column, so this
#     fixes the harvested record on its own; DataCite keeps serving the old document until a real
#     DATACITE=1 run happens, and the summary says so. Only rows that already carry a document are
#     re-rendered -- an accepted or declined publication has never had one, and minting one here
#     would invent a record the review workflow did not ask for. A regenerated document that does
#     not parse is reported and NOT stored.
#
#   APPEND=1  union the new affiliation into what the author already has instead of replacing.
#   IDS=1,2   restrict to those publication ids.
#   LIMIT=10  stop after the first ten candidates ("try a few first").
#
# Every publication the run involved is recorded in a tab-separated file under log/. It is
# idempotent: a second run finds the blobs already correct and reports them as unchanged, and the
# profile step finds its row already live.
namespace :publications do
  desc 'Point one author at one affiliation across their publications (dry run unless [.,.,apply])'
  task :update_author_affiliation, %i[user_id affiliation_id mode out] => :environment do |_task, args|
    user_id = args[:user_id].to_i
    affiliation_id = args[:affiliation_id].to_i
    abort 'usage: rake "publications:update_author_affiliation[USER_ID,AFFILIATION_ID,apply]"' unless
      user_id.positive? && affiliation_id.positive?

    # Aborting here rather than per-row: without the target affiliation there is no edit to make,
    # and a typo'd id would otherwise blank out every author's affiliation in the sweep.
    affiliation = Affiliation.find_by(id: affiliation_id)
    abort "affiliation #{affiliation_id} does not exist -- nothing to assign" if affiliation.nil?

    # No default: "repoint the profile" and "leave the profile alone" are different decisions and
    # a typo must not silently pick one.
    abort "USER_AFFILIATION must be one of #{AuthorAffiliationUpdate::Profile::MODES.join(', ')}" unless
      AuthorAffiliationUpdate.user_affiliation_mode_valid?

    apply = args[:mode].to_s.casecmp('apply').zero?
    reporter = AuthorAffiliationUpdate::Reporter.new(apply: apply, out: args[:out].presence,
                                                     user_id: user_id, affiliation: affiliation)
    AuthorAffiliationUpdate::Runner.new(user_id: user_id, affiliation: affiliation,
                                        apply: apply, reporter: reporter).run
    reporter.summary
  end
end

# Namespaced so the rake file does not leak helper methods into Object.
module AuthorAffiliationUpdate
  module_function

  # States in which DataCite already holds this DOI's metadata. Anything earlier (pending,
  # declined) has nothing on the DataCite side to correct, and uploading would mint a draft DOI
  # the review workflow never asked for.
  #
  # A method rather than a constant: the rake file's body runs before the :environment task has
  # loaded the app, so Publication is not defined yet at this point.
  def uploaded_states
    @uploaded_states ||= [
      Publication::STATE_DC_METADATA_UPLOADED,
      Publication::STATE_DC_DOI_REGISTERING,
      Publication::STATE_DC_DOI_REGISTERED,
      Publication::STATE_PUBCHEM_REGISTERING,
      Publication::STATE_PUBCHEM_REGISTERED,
      Publication::STATE_COMPLETING,
      Publication::STATE_COMPLETED,
      Publication::STATE_PUBLISHED,
    ].freeze
  end

  # The same guard the state transitions use. Outside it the app never talks to DataCite, so
  # neither does this task.
  def uploads_enabled?
    ENV['DATACITE_MODE'] == 'test' || ENV['PUBLISH_MODE'] == 'production'
  end

  def datacite?
    ENV['DATACITE'] == '1'
  end

  # Re-render the stored document without talking to DataCite. Worth having on its own because the
  # OAI-PMH feed serves `oai_metadata_xml` straight from the column, so this fixes the harvested
  # record even where an upload is impossible -- a staging copy, or a run made before the
  # credentials are in place. It leaves DataCite itself holding the old document, which is why it
  # reports separately instead of counting as a DataCite refresh.
  def refresh_xml?
    ENV['REFRESH_XML'] == '1'
  end

  # Storing a document that no parser accepts is how the malformed rows this repo already had to
  # repair once got there (see reupload_datacite_metadata.rake). Never write one again.
  def well_formed?(xml)
    return false if xml.blank?

    Nokogiri::XML(xml, &:strict)
    true
  rescue StandardError
    false
  end

  def append?
    ENV['APPEND'] == '1'
  end

  # nil means "leave the profile alone", which is the default.
  def user_affiliation_mode
    ENV['USER_AFFILIATION'].presence
  end

  def user_affiliation_mode_valid?
    user_affiliation_mode.nil? || Profile::MODES.include?(user_affiliation_mode)
  end

  # Affiliation ids to retire even though this run removed them from no blob. The superseded set is
  # normally derived from the sweep's own edits, but once the blobs are already correct -- a second
  # run, or a sweep applied in an earlier run -- there is nothing left to derive it from, and the
  # profile would keep pointing at the old row forever. Naming the id is the deliberate way out.
  def from_affiliation_ids
    ENV['FROM_AFFILIATION'].to_s.split(',').map { |id| id.strip.to_i }.reject(&:zero?)
  end

  def limit
    value = ENV['LIMIT'].to_i
    value.positive? ? value : nil
  end

  # jsonb containment so the sweep hits a column predicate instead of loading the table. Both the
  # integer and the string form of the id are probed: `creators` is written by two code paths
  # (Publishing#create_publication_tag from AR objects, the review API from JSON params) and the
  # latter can round-trip an id as a string. `author_ids` is probed as well so a publication that
  # lists the user as an author but carries no matching `creators` entry surfaces as a report line
  # rather than being silently missed.
  def probes(user_id)
    [
      ["taggable_data -> 'creators' @> ?::jsonb", [{ id: user_id }].to_json],
      ["taggable_data -> 'creators' @> ?::jsonb", [{ id: user_id.to_s }].to_json],
      ["taggable_data -> 'author_ids' @> ?::jsonb", user_id.to_json],
      ["taggable_data -> 'author_ids' @> ?::jsonb", user_id.to_s.to_json],
      ["taggable_data -> 'contributors' @> ?::jsonb", { id: user_id }.to_json],
      ["taggable_data -> 'contributors' @> ?::jsonb", [{ id: user_id }].to_json],
    ]
  end

  # Returns ids, not records: the blobs and the stored XML are big, so the run loads them a slice
  # at a time instead of holding the whole candidate set in memory.
  def candidate_ids(user_id)
    conditions = probes(user_id)
    scope = Publication.where(conditions.map(&:first).join(' OR '), *conditions.map(&:last))
    ids = ENV['IDS'].to_s.split(',').map { |id| id.strip.to_i }.reject(&:zero?)
    scope = scope.where(id: ids) if ids.any?
    scope = scope.limit(limit) if limit
    scope.order(:id).pluck(:id)
  end

  def default_out_path(apply)
    name = "author_affiliation_#{apply ? 'apply' : 'dryrun'}_#{Time.current.strftime('%Y%m%d-%H%M%S')}.tsv"
    Rails.root.join('log', name)
  end

  # Pure transform of one taggable_data blob. Both copies -- the publication's and the element
  # tag's -- have the same shape, so the same rewriter runs over each.
  class Rewriter
    def initialize(user_id:, affiliation:)
      @user_id = user_id
      @affiliation = affiliation
    end

    # Returns a new blob, or nil when this blob has no `creators` entry for the user (nothing to
    # do -- the caller decides whether that is worth reporting).
    def call(blob)
      data = (blob || {}).deep_dup
      mine = Array(data['creators']).select { |creator| mine?(creator) }
      contributors = my_contributors(data)
      return nil if mine.empty? && contributors.empty?

      mine.each { |creator| creator['affiliationIds'] = new_ids(creator) }
      contributors.each { |entry| rewrite_contributor(entry) }
      recompute(data)
      data
    end

    # The author is usually their own contributor as well, and the DataCite template renders that
    # block from its own keys -- so leaving it behind published a record naming both the new and
    # the old affiliation for the same person.
    def my_contributors(data)
      list = data['contributors'].is_a?(Array) ? data['contributors'] : [data['contributors']]
      list.select { |entry| mine?(entry) }
    end

    # `id` is an Integer in every blob written by the app, but compared as a string so a row that
    # stored it as "212" is still matched.
    def mine?(creator)
      creator.is_a?(Hash) && creator['id'].to_s == @user_id.to_s
    end

    private

    # APPEND=1 unions; the default replaces, because the usual reason to run this is that the
    # affiliation the author is currently pointed at is the wrong record.
    def new_ids(creator)
      current = Array(creator['affiliationIds']).map(&:to_i)
      AuthorAffiliationUpdate.append? ? (current | [@affiliation.id]) : [@affiliation.id]
    end

    # `contributors` keeps a parallel array of rendered strings, and the DataCite template falls
    # back to it whenever `rors` is empty (datacite_metadata_sample.html.erb, the `elsif` branch).
    # Updating the ids alone would leave that fallback printing the old affiliation.
    def rewrite_contributor(entry)
      entry['affiliationIds'] = new_ids(entry)
      entry['affiliations'] = new_affiliation_names(entry)
    end

    def new_affiliation_names(entry)
      names = Array(entry['affiliations']).map(&:to_s)
      AuthorAffiliationUpdate.append? ? (names | [@affiliation.output_full]) : [@affiliation.output_full]
    end

    # `author_ids`, `state`, `published_at` and everything else are left exactly as they are: this
    # task changes an affiliation, and a completed publication is a citable public record.
    def recompute(data)
      keep = referenced_ids(data)
      data['affiliation_ids'] = affiliation_ids(data, keep)
      data['affiliations'] = recompute_affiliations(data, keep)
      recompute_rors(data, keep)
    end

    # An entry already there is left alone: it is the snapshot taken at publication time, and
    # rewriting it would edit text this task was not asked to touch.
    def recompute_affiliations(data, keep)
      affiliations = kept(data['affiliations'], keep)
      affiliations[key] = @affiliation.output_full unless affiliations.key?(key)
      affiliations
    end

    # Only materialise `rors` when there is something to say; an empty key would be new noise in
    # the blob. Existing entries are filtered but never back-filled from the Affiliation table --
    # that would add ROR identifiers to authors this edit was not asked to touch.
    def recompute_rors(data, keep)
      rors = kept(data['rors'], keep)
      rors[key] = @affiliation.ror_id if @affiliation.ror_id.present? && rors[key].blank?
      data['rors'] = rors if rors.present? || data.key?('rors')
    end

    # Everything the blob still points at, from both author lists. Anything outside this set is
    # dead weight in `affiliations`/`rors` and would keep rendering into the DataCite XML.
    def referenced_ids(data)
      (creator_ids(data) + contributor_ids(data)).uniq
    end

    def creator_ids(data)
      Array(data['creators']).flat_map { |creator| Array(creator['affiliationIds']) }.compact.map(&:to_i)
    end

    # `contributors` is a Hash in everything the app publishes, but save_repo_authors also accepts
    # an Array, so both shapes have to be read here.
    def contributor_ids(data)
      list = data['contributors'].is_a?(Array) ? data['contributors'] : [data['contributors']]
      list.flat_map { |entry| entry.is_a?(Hash) ? Array(entry['affiliationIds']) : [] }.compact.map(&:to_i)
    end

    # Two writers disagree about this key's shape: Publishing#create_publication_tag stores one
    # array per creator, save_repo_authors stores a flat uniq list. Whichever shape the row
    # already uses is the one it keeps -- rewriting it would be an unrelated change to a frozen
    # record, and both readers cope with only their own shape.
    def affiliation_ids(data, keep)
      current = data['affiliation_ids']
      return keep unless current.is_a?(Array) && current.any?(Array)

      Array(data['creators']).map { |creator| Array(creator['affiliationIds']).map(&:to_i) }
    end

    # Keys are strings in the stored blob ("1600"); the ids they are matched against are Integers.
    def kept(hash, keep)
      return {} unless hash.is_a?(Hash)

      hash.select { |id, _| keep.include?(id.to_i) }
    end

    def key
      @key ||= @affiliation.id.to_s
    end
  end

  # The profile half of the edit: the author's own user_affiliations rows.
  #
  # Separate from the blob sweep because it answers a different question. The blobs are frozen
  # snapshots of past submissions; user_affiliations is what the NEXT submission reads, so fixing
  # one without the other leaves a resubmitted publication free to revert.
  class Profile
    MODES = %w[add replace end_date].freeze

    def initialize(user_id:, affiliation:, apply:, reporter:)
      @user_id = user_id
      @affiliation = affiliation
      @apply = apply
      @reporter = reporter
    end

    def run(superseded_ids)
      mode = AuthorAffiliationUpdate.user_affiliation_mode
      return @reporter.profile_skipped('USER_AFFILIATION unset -- profile left alone') if mode.nil?
      return @reporter.profile_skipped("user #{@user_id} not found") if user.nil?

      superseded = superseded_rows(superseded_ids)
      # Nothing came off the author's own creators list, so there is nothing this run can point at
      # as superseded. Inventing one would end-date a live affiliation on a hunch.
      return @reporter.profile_skipped(skip_note) if mode != 'add' && superseded.empty?

      plan = build_plan(mode, superseded)
      @reporter.profile_plan(plan)
      return unless @apply

      execute(plan)
      @reporter.profile_applied(current_ids)
    end

    private

    # Spelled out because this is the skip a caller is most likely to hit by surprise: applying the
    # blob sweep first and the profile second leaves the second run with nothing to point at.
    def skip_note
      'no superseded affiliation -- profile left alone (this run removed none; ' \
        'name the old id with FROM_AFFILIATION=<id> to retire it anyway)'
    end

    def user
      @user ||= User.find_by(id: @user_id)
    end

    # Live rows (acts_as_paranoid default scope) carrying an affiliation this sweep just removed.
    # The target is never superseded by itself.
    def superseded_rows(superseded_ids)
      named = AuthorAffiliationUpdate.from_affiliation_ids
      ids = (superseded_ids.to_a.map(&:to_i) | named) - [@affiliation.id]
      return [] if ids.empty?

      UserAffiliation.where(user_id: @user_id, affiliation_id: ids).order(:id).to_a
    end

    def build_plan(mode, superseded)
      live = rows_for_target.first
      deleted = live.nil? ? rows_for_target(deleted: true).first : nil
      carry = carry_over(superseded)
      { mode: mode, live: live, deleted: deleted, superseded: superseded, carry: carry,
        user_id: @user_id, before: current_ids, after: projected_ids(mode, superseded),
        target: target_note(live, deleted, carry), supersede: supersede_note(mode, superseded) }
    end

    def rows_for_target(deleted: false)
      scope = deleted ? UserAffiliation.only_deleted : UserAffiliation.all
      scope.where(user_id: @user_id, affiliation_id: @affiliation.id).order(:id)
    end

    # A superseded row usually carries the date the author actually joined, and sometimes the
    # `main` flag. With exactly one there is no ambiguity, so both are carried over; with none or
    # several, guessing would invent a start date, so both stay nil and the report says so.
    def carry_over(rows)
      return { from: nil, main: nil } if rows.size != 1

      { from: rows.first.from, main: rows.first.main, source: rows.first.id }
    end

    def target_note(live, deleted, carry)
      return "reactivate ua #{live.id} (clear to=#{live.to})" if live && expired?(live)
      return "ua #{live.id} already live -- left as is" if live
      return "restore soft-deleted ua #{deleted.id}" if deleted

      "create user_affiliations row (from #{carry[:from].inspect}, main #{carry[:main].inspect}, " \
        "#{carry[:source] ? "carried from ua #{carry[:source]}" : 'left nil -- 0 or several superseded rows'})"
    end

    def supersede_note(mode, rows)
      return 'existing rows left alone (add)' if mode == 'add'

      verb = mode == 'replace' ? 'soft-delete' : "set to=#{Date.current}"
      "#{verb} #{rows.map { |row| "ua #{row.id} (affiliation #{row.affiliation_id})" }.join(', ')}"
    end

    # Mirrors User#current_affiliations: not soft-deleted, and `to` unset or still in the future.
    def current_ids
      UserAffiliation.where(user_id: @user_id).reject { |row| expired?(row) }.map(&:affiliation_id).uniq.sort
    end

    # End-dating with today's date drops the row out immediately: the model compares `ua.to` with
    # `now()`, and midnight today is already in the past.
    def expired?(row)
      row.to.present? && row.to.to_time <= Time.zone.now
    end

    def projected_ids(mode, superseded)
      ids = current_ids
      ids -= superseded.map(&:affiliation_id) unless mode == 'add'
      (ids + [@affiliation.id]).uniq.sort
    end

    # Its own transaction: one decision about one user, independent of the per-publication writes
    # that have already committed.
    def execute(plan)
      ActiveRecord::Base.transaction do
        ensure_target(plan)
        supersede(plan)
      end
    end

    def ensure_target(plan)
      live = plan[:live]
      return live.update!(to: nil) if live && expired?(live)
      return if live
      # acts_as_paranoid keeps the row, so a re-add restores it instead of leaving two rows for
      # the same pair behind.
      return plan[:deleted].restore! if plan[:deleted]

      attributes = { user_id: @user_id, affiliation_id: @affiliation.id,
                     from: plan[:carry][:from], main: plan[:carry][:main] }
      UserAffiliation.create!(attributes.compact)
    end

    def supersede(plan)
      case plan[:mode]
      when 'replace' then plan[:superseded].each(&:destroy!)
      when 'end_date' then plan[:superseded].each { |row| row.update!(to: Date.current) }
      end
    end
  end

  # Walks the candidates one at a time so a single bad row cannot abort the sweep.
  class Runner
    def initialize(user_id:, affiliation:, apply:, reporter:)
      @user_id = user_id
      @apply = apply
      @reporter = reporter
      @rewriter = Rewriter.new(user_id: user_id, affiliation: affiliation)
      @profile = Profile.new(user_id: user_id, affiliation: affiliation, apply: apply, reporter: reporter)
      # Affiliation ids this sweep took off the author's own creators entries. The profile step
      # supersedes exactly these -- never a hardcoded id, and never a guess.
      @superseded = Set.new
    end

    def run
      ids = AuthorAffiliationUpdate.candidate_ids(@user_id)
      @reporter.scanned(ids.size)
      ids.each_slice(100) do |slice|
        Publication.where(id: slice).order(:id).each do |pub|
          process(pub)
        rescue StandardError => e
          @reporter.failed(pub, e.message)
        end
      end
      # Once, after the sweep, and even when nothing matched: `add` is still meaningful then.
      @profile.run(@superseded)
    end

    private

    def process(pub)
      before = pub.taggable_data || {}
      after = @rewriter.call(before)
      return @reporter.no_creator(pub, listed_as_author?(before)) if after.nil?

      note_superseded(before, after)
      tag = ElementTag.find_by(taggable_id: pub.element_id, taggable_type: pub.element_type)
      tag_after = tag_blob(tag)
      pending = after != before || !tag_after.nil?
      report(pub, "#{summarise(before, after)}; #{tag_note(tag, tag_after)}", pending)
      return unless @apply

      write(pub, after, tag, tag_after) if pending
      @reporter.applied(pub, refresh_metadata(pub), pending)
    end

    def report(pub, detail, pending)
      pending ? @reporter.planned(pub, detail) : @reporter.unchanged(pub, detail)
    end

    # What the profile step will supersede: only ids this sweep genuinely took off the author's
    # own creators entry, accumulated across the run.
    def note_superseded(before, after)
      was = (author_aff_ids(before) + contributor_aff_ids(before)).map(&:to_i)
      now = (author_aff_ids(after) + contributor_aff_ids(after)).map(&:to_i)
      @superseded.merge(was - now)
    end

    # The blob the element tag carries is the same structure under a 'publication' key. nil means
    # "nothing to mirror": no tag, no publication blob, or already correct.
    def tag_blob(tag)
      blob = tag&.taggable_data.is_a?(Hash) ? tag.taggable_data['publication'] : nil
      return nil unless blob.is_a?(Hash)

      rewritten = @rewriter.call(blob)
      rewritten == blob ? nil : rewritten
    end

    # One transaction per publication: the element tag must not be left describing a different
    # affiliation than the publication it mirrors.
    def write(pub, after, tag, tag_after)
      ActiveRecord::Base.transaction do
        pub.update!(taggable_data: after) if after != (pub.taggable_data || {})
        tag.update!(taggable_data: tag.taggable_data.merge('publication' => tag_after)) if tag_after
      end
    end

    # An upload already stores what it sent, so REFRESH_XML has nothing left to do after one; the
    # two only combine when the upload was skipped. Both stay outside the blob transaction.
    def refresh_metadata(pub)
      note = refresh_datacite(pub)
      return note if note == 'datacite uploaded'
      return note unless AuthorAffiliationUpdate.refresh_xml?

      "#{note}; #{refresh_local_xml(pub)}"
    end

    # Only rows that already carry a document are re-rendered. An accepted or declined publication
    # has never had one, and minting one here would invent a record the workflow did not ask for --
    # the same reasoning that keeps uploads to the states DataCite already knows about.
    def refresh_local_xml(pub)
      return 'xml skipped (scheme_only)' if pub.scheme_only
      return 'xml skipped (no stored document)' if pub.metadata_xml.blank?

      xml = pub.datacite_metadata_xml
      return 'xml NOT refreshed -- regenerated document does not parse' unless
        AuthorAffiliationUpdate.well_formed?(xml)

      pub.persit_datacite_metadata_xml!
      'xml refreshed locally (DataCite still holds the old document)'
    end

    # Opt-in, and outside the transaction: the upload is an HTTP call, and a rollback after a
    # successful upload would leave DataCite ahead of the database. Runs for every in-scope
    # publication rather than only the changed ones, so re-running with DATACITE=1 retries a row
    # whose upload failed even though its blob is already correct.
    def refresh_datacite(pub)
      return 'datacite skipped (DATACITE unset)' unless AuthorAffiliationUpdate.datacite?
      return 'datacite skipped (scheme_only)' if pub.scheme_only
      return "datacite skipped (state #{pub.state})" unless AuthorAffiliationUpdate.uploaded_states.include?(pub.state)
      return "datacite skipped (mode #{ENV['PUBLISH_MODE'] || 'unset'})" unless AuthorAffiliationUpdate.uploads_enabled?

      upload(pub)
      pub.persit_datacite_metadata_xml!
      'datacite uploaded'
    end

    def upload(pub)
      check(mds.upload_metadata(pub.datacite_metadata_xml), pub.doi&.full_doi)
      return unless ENV['REPO_VERSIONING'] == 'true' && pub.concept.present?

      check(mds.upload_metadata(pub.datacite_metadata_xml(for_concept: true)), 'concept')
    end

    # The body carries DataCite's reason -- a 422 says nothing useful in its status line.
    def check(resp, label)
      return if resp.is_a?(Net::HTTPSuccess)

      raise "DataCite rejected #{label}: #{resp.inspect} body: #{resp.body.to_s.strip.truncate(500)}"
    end

    def mds
      @mds ||= Repo::Datacite::Mds.new
    end

    def listed_as_author?(blob)
      Array(blob['author_ids']).any? { |id| id.to_s == @user_id.to_s }
    end

    def summarise(before, after)
      [
        "affiliationIds #{author_aff_ids(before)} -> #{author_aff_ids(after)}",
        "contributor #{contributor_aff_ids(before)} -> #{contributor_aff_ids(after)}",
        "affiliations #{keys_of(before, 'affiliations')} -> #{keys_of(after, 'affiliations')}",
        "rors #{keys_of(before, 'rors')} -> #{keys_of(after, 'rors')}",
        "affiliation_ids #{shape_of(after['affiliation_ids'])}",
      ].join('; ')
    end

    def author_aff_ids(blob)
      Array(blob['creators']).select { |creator| @rewriter.mine?(creator) }
                             .flat_map { |creator| Array(creator['affiliationIds']) }
    end

    def contributor_aff_ids(blob)
      list = blob['contributors'].is_a?(Array) ? blob['contributors'] : [blob['contributors']]
      list.select { |entry| @rewriter.mine?(entry) }.flat_map { |entry| Array(entry['affiliationIds']) }
    end

    def keys_of(blob, name)
      blob[name].is_a?(Hash) ? blob[name].keys.sort : []
    end

    def shape_of(value)
      return 'absent' unless value.is_a?(Array)

      value.any?(Array) ? 'nested' : 'flat'
    end

    def tag_note(tag, tag_after)
      return 'tag MISSING (no element_tag row)' if tag.nil?
      return 'tag has no publication blob' unless tag.taggable_data.is_a?(Hash) &&
                                                  tag.taggable_data['publication'].is_a?(Hash)
      return 'tag already current' if tag_after.nil?

      'tag mirrored'
    end
  end

  # Prints as it goes and keeps a tab-separated record next to it, so a long apply run can be
  # followed live and audited afterwards.
  class Reporter
    COLUMNS = %w[publication_id element_type element_id state doi outcome detail].freeze

    UPLOADED_NOTICE = 'DataCite: metadata_xml / oai_metadata_xml were regenerated and re-uploaded'
    LOCAL_NOTICE = 'DataCite: metadata_xml / oai_metadata_xml were regenerated LOCALLY -- nothing ' \
                   'was uploaded, so DataCite still serves the old affiliation'
    UNTOUCHED_NOTICE = 'DataCite: NOT touched -- metadata_xml / oai_metadata_xml still carry the ' \
                       'old affiliation'

    def initialize(apply:, user_id:, affiliation:, out: nil)
      @apply = apply
      @user_id = user_id
      @path = out || AuthorAffiliationUpdate.default_out_path(apply)
      @counts = Hash.new(0)
      @profile_lines = []
      @file = File.open(@path, 'w')
      @file.puts(COLUMNS.join("\t"))
      announce(user_id, affiliation)
    end

    def scanned(count)
      @counts[:scanned] = count
      say "publications referencing the author: #{count}"
    end

    def planned(pub, detail)
      @counts[:planned] += 1
      record(pub, 'change', detail)
      say "  #{pub.id} #{pub.element_type} #{pub.state} #{detail}"
    end

    # Idempotency: a second run lands here for everything the first one fixed.
    def unchanged(pub, detail)
      @counts[:unchanged] += 1
      record(pub, 'unchanged', detail)
    end

    # The containment prefilter matched on `author_ids` but no `creators` entry carries the id.
    # Reported rather than skipped: it means the two lists disagree, which is worth a look.
    def no_creator(pub, listed)
      @counts[:no_creator] += 1
      reason = listed ? 'in author_ids but absent from creators' : 'no creators entry for this user'
      record(pub, 'no_creator', reason)
      say "  #{pub.id} #{pub.element_type} #{pub.state} SKIPPED: #{reason}"
    end

    # A row that needed no blob edit still passes through here, because DATACITE=1 re-uploads
    # regardless -- but it only earns a line when something actually happened.
    def applied(pub, note, changed)
      uploaded = note == 'datacite uploaded'
      refreshed = note.include?('xml refreshed locally')
      tally(changed: changed, uploaded: uploaded, refreshed: refreshed)
      return unless changed || uploaded || refreshed

      record(pub, changed ? 'applied' : 'metadata_only', note)
    end

    def tally(changed:, uploaded:, refreshed:)
      @counts[:applied] += 1 if changed
      @counts[:datacite] += 1 if uploaded
      @counts[:xml] += 1 if refreshed
    end

    def failed(pub, message)
      @counts[:failed] += 1
      record(pub, 'failed', message.to_s.tr("\t\n", '  '))
      say "  #{pub.id} FAILED: #{message}"
    end

    # One line, once per run: this is a profile edit, not a per-publication one.
    def profile_skipped(reason)
      @profile_lines = ["user_affiliations: skipped -- #{reason}"]
      profile_row(@user_id, 'profile_skipped', reason)
    end

    def profile_plan(plan)
      @profile_lines = [
        "user_affiliations (USER_AFFILIATION=#{plan[:mode]}) for user #{plan[:user_id]}:",
        "  target      : #{plan[:target]}",
        "  superseded  : #{plan[:supersede]}",
        "  current_affiliations #{plan[:before].inspect} -> #{plan[:after].inspect}",
        *add_mode_warning(plan),
      ]
      profile_row(plan[:user_id], 'profile_plan',
                  [plan[:target], plan[:supersede], "current #{plan[:before]} -> #{plan[:after]}"].join('; '))
    end

    def profile_applied(ids)
      @counts[:profile] += 1
      @profile_lines << "  APPLIED -- current_affiliations is now #{ids.inspect}"
      profile_row(@user_id, 'profile_applied', "current #{ids}")
    end

    def summary
      @file.close
      @profile_lines.each { |line| say line }
      say format(
        'done -- scanned %<scanned>d, to change %<planned>d, already correct %<unchanged>d, ' \
        'no creators entry %<no_creator>d, applied %<applied>d, xml refreshed %<xml>d, ' \
        'datacite refreshed %<datacite>d, failed %<failed>d',
        @counts.slice(:scanned, :planned, :unchanged, :no_creator, :applied, :xml, :datacite, :failed)
               .reverse_merge(scanned: 0, planned: 0, unchanged: 0, no_creator: 0, applied: 0, xml: 0,
                              datacite: 0, failed: 0),
      )
      say 'dry run -- nothing was written' unless @apply
      say datacite_notice
      say "record: #{@path}"
    end

    private

    def announce(user_id, affiliation)
      say "mode: #{@apply ? 'APPLY' : 'DRY RUN'}   #{AuthorAffiliationUpdate.append? ? 'APPEND' : 'REPLACE'}"
      say "author: user #{user_id}   affiliation: #{affiliation.id} #{affiliation.output_full.inspect} " \
          "ror: #{affiliation.ror_id.presence.inspect}"
      say "datacite: #{datacite_mode}"
      say "metadata_xml: #{xml_mode}"
      say "user_affiliations: #{profile_mode}"
      say "record: #{@path}"
    end

    def datacite_mode
      if AuthorAffiliationUpdate.datacite?
        "on   uploads #{upload_mode}"
      else
        "off (set DATACITE=1 to refresh)   uploads would be #{upload_mode}"
      end
    end

    def xml_mode
      return 'regenerated locally, no upload' if AuthorAffiliationUpdate.refresh_xml?

      'left as stored (set REFRESH_XML=1 to regenerate without uploading)'
    end

    def upload_mode
      return 'enabled' if AuthorAffiliationUpdate.uploads_enabled?

      "disabled (mode #{ENV['PUBLISH_MODE'] || 'unset'})"
    end

    # Spelled out every run so nobody reads "applied" as "the public record moved". Three outcomes,
    # and the difference between the middle one and the last one is what a reader is most likely to
    # get wrong: a local refresh fixes the OAI-PMH feed while DataCite still serves the old text.
    def datacite_notice
      return UNTOUCHED_NOTICE unless @apply
      return UPLOADED_NOTICE if AuthorAffiliationUpdate.datacite?
      return LOCAL_NOTICE if AuthorAffiliationUpdate.refresh_xml?

      UNTOUCHED_NOTICE
    end

    def mode_label
      AuthorAffiliationUpdate.user_affiliation_mode || 'off'
    end

    def profile_mode
      return AuthorAffiliationUpdate.user_affiliation_mode if AuthorAffiliationUpdate.user_affiliation_mode

      "off (set USER_AFFILIATION=#{Profile::MODES.join('|')})"
    end

    # Loud on purpose: `add` is the mode that looks harmless and is not. Publishing#create_publication_tag
    # stamps `current_affiliations.map(&:id)` into every new submission, so leaving the old row live
    # means the next publication carries both ids -- the author shown twice, once per institute.
    def add_mode_warning(plan)
      return [] unless plan[:mode] == 'add' && plan[:after].size > 1

      ["  WARNING     : add leaves #{plan[:after].size} current affiliations #{plan[:after].inspect}. " \
       'The next submission stamps ALL of them into its blob ' \
       '(Publishing#create_publication_tag writes current_affiliations.map(&:id)). ' \
       'Use replace or end_date to end up with just the new one.']
    end

    def record(pub, outcome, detail)
      record_row([pub.id, pub.element_type, pub.element_id, pub.state, pub.doi&.full_doi, outcome, detail])
    end

    # The profile step has no publication, so it writes its own row shape into the same file: id
    # '-', type UserAffiliation, element_id = the user, state = the mode.
    def profile_row(user_id, outcome, detail)
      record_row(['-', 'UserAffiliation', user_id, mode_label, nil, outcome, detail])
    end

    def record_row(values)
      @file.puts(values.join("\t"))
      @file.flush
    end

    def say(message)
      Rails.logger.info("[update_author_affiliation] #{message}")
      puts message
    end
  end
end
