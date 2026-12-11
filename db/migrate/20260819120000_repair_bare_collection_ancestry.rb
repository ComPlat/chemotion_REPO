# frozen_string_literal: true

# Repair collections whose ancestry was stored in the pre-4.x materialized_path
# shape ('<parent_id>') instead of materialized_path2 ('/<grandparent_id>/<parent_id>/').
#
# Repo::EmbargoHandler.handle_embargo_collections wrote the bare parent id through
# `update_columns` on release, so ancestry's format validation never saw it. Such a
# bundle never matches the "ancestry LIKE '%/<id>/%'" lookups the publication search
# uses, so it is absent from the EMBARGOES facet on the publications page while all
# of its publications stay visible — the discrepancy that surfaced this.
class RepairBareCollectionAncestry < ActiveRecord::Migration[6.1]
  # Local model: plain AR, so soft-deleted rows are repaired too and no app-level
  # validation or callback runs on a row that is invalid by definition.
  class Collection < ActiveRecord::Base
    self.table_name = 'collections'
  end

  def up
    Collection.where("ancestry ~ '^[0-9]+$'").find_each do |col|
      parent = Collection.find_by(id: col.ancestry)
      next say("collection #{col.id}: parent #{col.ancestry} not found, left unchanged") if parent.nil?

      # A parent that is itself malformed cannot give a trustworthy path.
      unless parent.ancestry.to_s.start_with?('/')
        next say("collection #{col.id}: parent #{parent.id} ancestry #{parent.ancestry.inspect} " \
                 'is not materialized_path2, left unchanged')
      end

      was = col.ancestry
      col.update_columns(ancestry: "#{parent.ancestry}#{parent.id}/")
      say("collection #{col.id} (#{col.label}): ancestry #{was.inspect} -> #{col.ancestry.inspect}")
    end
  end

  def down
    # No-op: the bare form is invalid under ancestry 4.x, restoring it would
    # re-break the lookups this migration exists to fix.
  end
end
