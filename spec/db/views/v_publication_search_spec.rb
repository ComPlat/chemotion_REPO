# frozen_string_literal: true

require 'rails_helper'

# Sanity check on the publication search union view: column shape, primary
# key, and that completed Sample/Reaction publications are reachable.
describe VPublicationSearch do
  let!(:sample_pub) do
    sample = create(:sample)
    create(:publication, element: sample, state: 'completed',
                         published_at: 2.days.ago, deleted_at: nil)
  end

  it 'exposes the documented columns' do
    expected = %w[publication_id element_type element_id published_by published_at
                  year_published doi_id scheme_only reaction_rxno
                  molecule_id mol_iupac_name mol_inchikey mol_inchistring
                  mol_cano_smiles mol_sum_formular
                  author_ids ontology_term_ids ontology_term_labels
                  institution_names embargo_label ana_count molecule_archive
                  compound_provided_by compound_group user_label_ids]
    expect(described_class.column_names).to include(*expected)
  end

  # The Molecule Archive data type: Sample publications whose sample carries an
  # x-vial number. Both branches compute it, so it is checked in each.
  describe 'molecule_archive' do
    def tag_xvial!(sample)
      sample.tag.update!(taggable_data: sample.tag.taggable_data.merge('xvial' => { 'num' => 'X1' }))
    end

    def flag_of(pub)
      described_class.find_by(publication_id: pub.id).molecule_archive
    end

    it 'flags an x-vial sample in the snapshot and in the delta' do
      fresh_pub = create(:publication, element: create(:sample), published_at: 1.hour.ago)
      tag_xvial!(sample_pub.element)
      tag_xvial!(fresh_pub.element)
      MvPublicationSearchSnapshot.refresh(concurrently: false)

      expect(flag_of(sample_pub)).to be true
      expect(flag_of(fresh_pub)).to be true
    end

    # The snapshot takes these from the local copy of the Compound Platform data
    # when it refreshes; the delta reads the copy live (see repo_search_api_spec).
    it 'carries the compound details of an archive sample' do
      tag_xvial!(sample_pub.element)
      ActiveRecord::Base.connection.execute(<<~SQL.squish)
        INSERT INTO compound_open_data_caches (x_data, synced_at)
        VALUES ('{"xid": "X1", "provided_by": "Jane Doe", "group": "Example Group"}', NOW())
      SQL
      MvPublicationSearchSnapshot.refresh(concurrently: false)

      row = described_class.find_by(publication_id: sample_pub.id)
      expect([row.compound_provided_by, row.compound_group]).to eq(['Jane Doe', 'Example Group'])
    end

    it 'leaves untagged samples and reactions out' do
      reaction_pub = create(:publication, element_type: 'Reaction', published_at: 1.hour.ago)
      MvPublicationSearchSnapshot.refresh(concurrently: false)

      expect(flag_of(sample_pub)).to be false
      expect(flag_of(reaction_pub)).to be false
    end
  end

  it 'returns a row for a freshly published completed Sample publication' do
    # Two-day-old pub: lives in the snapshot (post-refresh) and outside the
    # 6 h delta. Refresh first so the snapshot is populated.
    MvPublicationSearchSnapshot.refresh(concurrently: false)
    row = described_class.find_by(publication_id: sample_pub.id)
    expect(row).not_to be_nil
    expect(row.element_type).to eq 'Sample'
    expect(row.year_published).to eq sample_pub.published_at.year
  end

  # Pins the delta window itself. 9 h sits inside the old 12 h window and
  # outside the current 6 h one, so a widening/narrowing regression fails here
  # rather than silently changing which rows the union view recomputes live.
  describe 'the 6 h delta window' do
    def delta_publication_ids
      ActiveRecord::Base.connection.select_values('SELECT publication_id FROM v_publication_search_delta')
    end

    it 'includes a publication published inside the window' do
      pub = create(:publication, element: create(:sample), state: 'completed',
                                 published_at: 1.hour.ago, deleted_at: nil)
      expect(delta_publication_ids).to include(pub.id)
    end

    it 'excludes a publication published before the window' do
      pub = create(:publication, element: create(:sample), state: 'completed',
                                 published_at: 9.hours.ago, deleted_at: nil)
      expect(delta_publication_ids).not_to include(pub.id)
    end

    # The two tests above pin the delta in isolation, which is not enough: the
    # window is written in two separate .sql files, and the union view is only
    # correct while they agree. v_publication_search takes snapshot rows
    # *older* than its literal, v_publication_search_delta takes publications
    # *newer* than its own. A 9 h publication sits in the band between 6 h and
    # the old 12 h, so it catches drift in either direction:
    #   delta widened alone   -> snapshot AND delta both claim it -> 2 rows
    #   snapshot widened alone-> neither claims it                -> 0 rows
    # Neither shows up in the per-view tests, and the existing dedup spec
    # (10 days / 1 hour) straddles the band without ever landing in it.
    it 'hands a publication older than the window to exactly one branch' do
      pub = create(:publication, element: create(:sample), state: 'completed',
                                 published_at: 9.hours.ago, deleted_at: nil)
      MvPublicationSearchSnapshot.refresh(concurrently: false)
      expect(described_class.where(publication_id: pub.id).count).to eq 1
    end
  end

  # Every stored label id, public or not: the search applies the public-only
  # rule when it reads the column.
  it 'carries the label ids stored on the publication' do
    labelled = create(:publication, element_type: 'Sample', published_at: 2.days.ago,
                                    taggable_data: { 'user_labels' => [7, 9] })
    MvPublicationSearchSnapshot.refresh(concurrently: false)

    expect(described_class.find_by(publication_id: labelled.id).user_label_ids).to eq([7, 9])
    expect(described_class.find_by(publication_id: sample_pub.id).user_label_ids).to eq([])
  end

  it 'is read-only' do
    MvPublicationSearchSnapshot.refresh(concurrently: false)
    row = described_class.first
    expect(row).not_to be_nil
    expect(row).to be_readonly
  end
end
