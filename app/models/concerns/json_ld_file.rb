# frozen_string_literal: true

# The JSON-LD of a published publication, stored as a file beside its zip
# archives, public/zip/jsonld/<year>/<month>/publication_<Type>_<id>_<token>.jsonld,
# with its path relative to public/ kept in taggable_data like zip_file_path.
# The web server serves public/, so the random token keeps the file of a
# publication that is later withdrawn from being found by its id.
# The landing page embeds it and building it looks terms up at OLS and
# citations at dx.doi.org, so it is stored once the publication tree is
# published and again whenever its DataCite record is regenerated.
module JsonLdFile
  extend ActiveSupport::Concern

  JSON_LD_DIR = 'zip/jsonld'

  # The directory the stored paths are relative to.
  def self.public_dir
    Rails.public_path
  end

  # The stored record, or nil when none is stored or it cannot be read.
  def json_ld_record
    path = json_ld_file_path
    return unless path && File.exist?(path)

    JSON.parse(File.read(path))
  rescue JSON::ParserError, SystemCallError => e
    logger(["JSON-LD file not read: #{e.message}"])
    nil
  end

  def json_ld_file_path
    path = taggable_data&.dig('json_ld_file_path')
    path && JsonLdFile.public_dir.join(path).to_s
  end

  # A failure must not hold up publishing: it leaves the file as it was, and
  # publications:store_json_ld catches it up. Returns whether a file was
  # written. A file built while OLS could not answer for a term is written
  # anyway, and StoreJsonLdJob builds it again unless retry_ols is false.
  def store_json_ld!(retry_ols: true)
    # A bundle has no JSON-LD of its own.
    return false if element_type == 'Collection'

    # A scheme-only record would be identified by a DOI that is never registered.
    if scheme_only
      remove_json_ld_file
      return false
    end

    json_ld_service.ols_missed = false
    record = json_ld.presence
    if record
      write_json_ld_file(record)
      StoreJsonLdJob.set(wait: StoreJsonLdJob::RETRY_AFTER).perform_later(id) if retry_ols && json_ld_service.ols_missed
      true
    else
      remove_json_ld_file
      false
    end
  rescue StandardError => e
    logger(["JSON-LD not stored: #{e.message}"])
    false
  end

  private

  # A file once written keeps its path, token included, so rewriting it leaves
  # no copy behind at another address.
  def write_json_ld_file(record)
    relative = stored_json_ld_file_path || new_json_ld_file_path
    path = JsonLdFile.public_dir.join(relative)
    FileUtils.mkdir_p(path.dirname)
    # Written aside under a name of its own and renamed, so neither a reader
    # nor a concurrent writer sees half a file.
    tmp = "#{path}.#{SecureRandom.hex(4)}.tmp"
    begin
      File.write(tmp, record.to_json)
      File.rename(tmp, path)
    ensure
      FileUtils.rm_f(tmp)
    end
    remember_json_ld_file(relative)
  end

  # Read from the row rather than this instance: a job that loaded the
  # publication before another process wrote its file must reuse that token.
  def stored_json_ld_file_path
    Publication.where(id: id).pick(Arel.sql("taggable_data->>'json_ld_file_path'")).presence
  end

  def new_json_ld_file_path
    date = published_at || Time.current
    File.join(JSON_LD_DIR, date.year.to_s, date.month.to_s,
              "publication_#{element_type}_#{id}_#{SecureRandom.hex(8)}.jsonld")
  end

  def remove_json_ld_file
    path = json_ld_file_path
    FileUtils.rm_f(path) if path
    remember_json_ld_file(nil)
  end

  # Only this key is written, so a concurrent change to the rest of
  # taggable_data is not overwritten.
  def remember_json_ld_file(relative)
    sql = if relative
            ["taggable_data = jsonb_set(coalesce(taggable_data, '{}'), '{json_ld_file_path}', to_jsonb(?::text))",
             relative]
          else
            "taggable_data = taggable_data - 'json_ld_file_path'"
          end
    Publication.where(id: id).update_all(sql) # rubocop:disable Rails/SkipsModelValidations
    data = (taggable_data || {}).except('json_ld_file_path')
    data['json_ld_file_path'] = relative if relative
    self.taggable_data = data
    clear_attribute_change(:taggable_data)
  end
end
