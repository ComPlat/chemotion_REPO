# frozen_string_literal: true

require 'rails_helper'

# Smoke-level parity check between the live and MV-backed facet helpers.
# We don't aim to enforce identical row counts (the MV path uses the
# precomputed snapshot+delta union, the live path joins live tables), only
# that the public method shapes are stable when the flag toggles.
describe RepoSearchFacetHelpersMv do
  let(:helper) do
    Class.new do
      include RepoSearchFacetHelpersMv
    end.new
  end

  before do
    create(:sample) # ensure at least one row exists in publications/samples
    MvPublicationSearchSnapshot.refresh(concurrently: false)
  end

  context 'with flag off (live path)' do
    before { RepoSearchConfig.use_mv = false }

    it 'base_publication_scope returns a Publication relation' do
      expect(helper.base_publication_scope.klass).to eq(Publication)
    end

    it 'facet_years returns an array of {value, count}' do
      result = helper.facet_years(helper.base_publication_scope)
      expect(result).to be_an(Array)
      result.each { |r| expect(r.keys).to include(:value, :count) }
    end

    # The "Reaction" element choice must mean full reactions only — scheme-only
    # reactions share element_type 'Reaction' and are a separate facet choice.
    describe '#filter_by_element_group excludes scheme-only reactions' do
      let(:base) { helper.base_publication_scope }
      let(:scheme_false) { "scheme_only')::boolean, FALSE) = FALSE" }

      it 'excludes scheme-only reactions when Reaction is picked (scheme_only nil)' do
        sql = helper.filter_by_element_group(base, ['Reaction'], nil).to_sql
        expect(sql).to include(scheme_false)
      end

      it 'applies no scheme filter on the default (no element choice picked)' do
        expect(helper.filter_by_element_group(base, [], nil).to_sql).to eq(base.to_sql)
      end

      it 'unions scheme-only reactions back in when scheme_only is true' do
        sql = helper.filter_by_element_group(base, ['Reaction'], true).to_sql
        expect(sql).to include("scheme_only')::boolean, FALSE) = TRUE")
      end

      it 'matches Molecule Archive samples through their x-vial tag' do
        sql = helper.filter_by_element_group(base, ['MoleculeArchive'], nil).to_sql
        expect(sql).to match(/publications\.element_id IN \( ?SELECT et\.taggable_id FROM element_tags et/)
      end
    end

    it 'filter_by_user_labels matches through the public-label guard' do
      sql = helper.filter_by_user_labels(helper.base_publication_scope, [1]).to_sql
      expect(sql).to include('ul.access_level = 2')
      expect(sql).to include("publications.taggable_data -> 'user_labels'")
    end
  end

  context 'with flag on (MV path)' do
    before { RepoSearchConfig.use_mv = true }

    after { RepoSearchConfig.use_mv = false }

    it 'base_publication_scope returns a VPublicationSearch relation' do
      expect(helper.base_publication_scope.klass).to eq(VPublicationSearch)
    end

    it 'facet_years returns an array of {value, count}' do
      result = helper.facet_years(helper.base_publication_scope)
      expect(result).to be_an(Array)
      result.each { |r| expect(r.keys).to include(:value, :count) }
    end

    it 'facet_element_types returns an array of {value, count}' do
      result = helper.facet_element_types(helper.base_publication_scope)
      expect(result).to be_an(Array)
      result.each { |r| expect(r.keys).to include(:value, :count) }
    end

    it 'apply_filters returns a VPublicationSearch scope' do
      scope = helper.apply_filters(helper.base_publication_scope, { years: [2025] })
      expect(scope.klass).to eq(VPublicationSearch)
    end

    # The element group is shared with the live path; only the column names differ.
    it 'filter_by_element_group uses the MV columns' do
      sql = helper.filter_by_element_group(helper.base_publication_scope, %w[Reaction MoleculeArchive], nil).to_sql
      expect(sql).to include("element_type = 'Reaction' AND scheme_only = FALSE")
      expect(sql).to include('(molecule_archive = TRUE)')
      expect(sql).not_to match(/publications\.|element_tags/)
    end

    # Membership comes from the view's user_label_ids; which labels are public
    # is still checked against user_labels at query time.
    it 'filter_by_user_labels matches the view column against live public labels' do
      sql = helper.filter_by_user_labels(helper.base_publication_scope, [1]).to_sql
      expect(sql).to include('user_label_ids && ARRAY(')
      expect(sql).to include('ul.access_level = 2')
    end

    it 'facet_user_labels returns an array of {value, label, color, count}' do
      result = helper.facet_user_labels(helper.base_publication_scope)
      expect(result).to be_an(Array)
      result.each { |r| expect(r.keys).to include(:value, :label, :color, :count) }
    end
  end

  # Regression: a structure search that matches nothing makes
  # `filter_by_structure` return `scope.none`, whose `to_sql` is "". Splicing
  # that into the raw facet SQL produced `FROM ()` and raised
  # `PG::SyntaxError`, 500-ing GET /api/v1/repo_search/facets in production
  # (2026-09-07 01:56). Every facet must degrade to an empty list instead.
  describe 'zero-hit structure search' do
    # facet_reaction_types/facet_embargoes take the ActiveRecord path on the
    # MV side, so the raw-SQL facets differ per path.
    live_facets = %i[facet_years facet_authors facet_reaction_types
                     facet_ontologies facet_institutions facet_embargoes
                     facet_user_labels].freeze
    mv_facets = %i[facet_authors facet_ontologies facet_institutions
                   facet_user_labels].freeze

    def empty_structure_scope(helper)
      # [] means "structure searched, nothing matched" (nil means "not searched")
      helper.filter_by_structure(helper.base_publication_scope, [])
    end

    context 'with flag off (live path)' do
      before { RepoSearchConfig.use_mv = false }

      it 'renders the empty scope as no SQL at all' do
        expect(empty_structure_scope(helper).to_sql).to eq('')
      end

      live_facets.each do |facet|
        it "#{facet} returns [] instead of raising PG::SyntaxError" do
          expect(helper.public_send(facet, empty_structure_scope(helper))).to eq([])
        end
      end
    end

    context 'with flag on (MV path)' do
      before { RepoSearchConfig.use_mv = true }

      it 'renders the empty scope as no SQL at all' do
        expect(empty_structure_scope(helper).to_sql).to eq('')
      end

      mv_facets.each do |facet|
        it "#{facet} returns [] instead of raising PG::SyntaxError" do
          expect(helper.public_send(facet, empty_structure_scope(helper))).to eq([])
        end
      end
    end
  end

  # A product published with a scheme-only reaction is no search hit: it has no
  # registered DOI and no sample page.
  describe 'base_publication_scope with a scheme-only product' do
    let!(:product_pub) do
      create(:publication, element_type: 'Sample', state: Publication::STATE_COMPLETED,
                           taggable_data: { 'scheme_only' => true })
    end
    let!(:sample_pub) { create(:publication, element_type: 'Sample', state: Publication::STATE_COMPLETED) }

    after { RepoSearchConfig.use_mv = false }

    it 'leaves it out on the live path' do
      RepoSearchConfig.use_mv = false
      ids = helper.base_publication_scope.pluck(:id)

      expect(ids).to include(sample_pub.id)
      expect(ids).not_to include(product_pub.id)
    end

    it 'leaves it out on the MV path' do
      MvPublicationSearchSnapshot.refresh(concurrently: false)
      RepoSearchConfig.use_mv = true
      ids = helper.base_publication_scope.pluck(:publication_id)

      expect(ids).to include(sample_pub.id)
      expect(ids).not_to include(product_pub.id)
    end
  end
end
