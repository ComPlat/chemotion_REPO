# frozen_string_literal: true

require 'rails_helper'

describe Chemotion::PublicRepoAPI do
  # Regression: per_page=0 (reachable from crawlers/fuzzers, never the UI) used to raise
  # Kaminari::ZeroPerPageOperation / FloatDomainError while building the X-Total-Pages header.
  # reset_pagination_page now coerces a non-positive per_page to the default page size (10).
  before do
    chemotion = User.chemotion_user || create(:person, email: ENV['SYS_EMAIL'])
    Collection.public_collection || create(:collection, user_id: chemotion.id, label: ENV['PUBLIC_COLL'])
  end

  # Regression: a request without `type` (direct API calls; the UI always sends one) raised
  # NoMethodError on nil, and so did a type no public analysis has.
  describe 'POST /api/v1/public/inchikey' do
    let(:molecule) { create(:molecule) }
    let(:sample) { create(:sample, molecule: molecule) }
    let(:analysis) do
      sample.container.children.find_by(container_type: 'analyses')
            .children.create!(container_type: 'analysis', extended_metadata: { 'kind' => 'CHMO:0000593 | 1H NMR' })
    end

    before do
      Collection.public_collection.samples << sample
      analysis
    end

    def query(params)
      post '/api/v1/public/inchikey', params: { inchikey: molecule.inchikey }.merge(params)
      JSON.parse(response.body)
    end

    it 'sends a request without a type to the molecule page' do
      expect(query({})).to eq("/molecules/#{molecule.id}")
    end

    it 'sends a type no public analysis has to the molecule page' do
      expect(query(type: 'CHMO:0000470|massspectrometry')).to eq("/molecules/#{molecule.id}")
    end

    it 'sends a matching type to its dataset page' do
      expect(query(type: 'CHMO:0000593|1HNMR')).to eq("/datasets/#{analysis.id}")
    end
  end

  # `name` was checked with /^...$/, which accepts a value if any one of its lines matches, and
  # was then written into the Embargo query as a string literal, so a second line could carry
  # SQL. The pattern's nested quantifier also backtracked exponentially on a long name that ends
  # in a rejected character, holding the Puma thread.
  describe 'GET /api/v1/public/find_adv_values' do
    let(:published_elements) do
      create(:collection, user_id: User.chemotion_user.id, label: 'Published Elements')
    end

    before do
      create(:collection, user_id: User.chemotion_user.id, label: 'ABC_2024-01-01', parent: published_elements)
    end

    def find_embargo(name)
      get '/api/v1/public/find_adv_values', params: { adv_type: 'Embargo', name: name }
    end

    it 'suggests the embargo bundles whose label starts with the name, ignoring case' do
      find_embargo('abc')

      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)['result'].pluck('label')).to eq(['ABC_2024-01-01'])
    end

    it 'refuses a name with a second line' do
      find_embargo("x\n') OR 1=1) --")

      expect(response).to have_http_status(:bad_request)
    end

    it 'refuses a long name ending in a rejected character without backtracking' do
      Timeout.timeout(5) { find_embargo("#{'a' * 30}!") }

      expect(response).to have_http_status(:bad_request)
    end
  end

  # The listings declare `paginate ... max_per_page: 100`, yet per_page=200 returned 200 rows.
  # A larger value is now clamped rather than refused, so external callers keep working.
  shared_examples 'a listing capped at 100 per page' do |path|
    it 'clamps a larger per_page to 100' do
      get path, params: { per_page: 200 }

      expect(response).to have_http_status(:ok)
      expect(response.headers['X-Per-Page']).to eq('100')
    end

    it 'keeps the page sizes the repository UI offers' do
      [10, 20, 50, 100].each do |per_page|
        get path, params: { per_page: per_page }

        expect(response.headers['X-Per-Page']).to eq(per_page.to_s)
      end
    end
  end

  # Regression: no listing declares `offset`, so it reached Kaminari's `padding` unchecked, which
  # raises ArgumentError for a negative value: `offset=-1` answered 500. One past PostgreSQL's
  # bigint answered 500 too, with ActiveRecord::RangeError.
  shared_examples 'a listing tolerating an out-of-range offset' do |path|
    it 'treats a negative offset as none' do
      get path, params: { offset: -1 }

      expect(response).to have_http_status(:ok)
      expect(response.headers['X-Offset']).to eq('0')
    end

    it 'lowers an offset past bigint to MAX_OFFSET' do
      get path, params: { offset: '99999999999999999999' }

      expect(response).to have_http_status(:ok)
      expect(response.headers['X-Offset']).to eq(ParamsHelpers::MAX_OFFSET.to_s)
    end
  end

  describe 'GET /api/v1/public/molecules' do
    it 'coerces per_page=0 instead of raising ZeroPerPageOperation' do
      get '/api/v1/public/molecules', params: { per_page: 0 }

      expect(response).to have_http_status(:ok)
      expect(response.headers['X-Per-Page']).to eq('10')
    end

    it_behaves_like 'a listing capped at 100 per page', '/api/v1/public/molecules'
    it_behaves_like 'a listing tolerating an out-of-range offset', '/api/v1/public/molecules'

    context 'with published samples in the public collection' do
      let(:public_collection) do
        create(:collection, user_id: User.chemotion_user.id, label: 'Public Molecules Fixture')
      end
      let(:samples) do
        Array.new(2) do |i|
          sample = create(:sample)
          sample.collections << public_collection
          create(:publication, element: sample, state: 'completed',
                               published_at: Time.zone.parse('2024-01-01') + i.days)
          sample
        end
      end
      let(:root) { Publication.find_by(element_type: 'Sample', element_id: samples.first.id) }

      before do
        allow(Collection).to receive_messages(public_collection: public_collection,
                                              public_collection_id: public_collection.id)
      end

      def page_two
        get '/api/v1/public/molecules', params: { page: 2, per_page: 1 }
        JSON.parse(response.body)['molecules']
      end

      # rank() gave two samples of one molecule published at the same instant both rank 1, so the
      # molecule was listed twice; row_number() picks the newer sample.
      it 'lists a molecule whose newest samples share a published_at once', :aggregate_failures do
        twin = create(:sample, molecule: samples.first.molecule)
        twin.collections << public_collection
        create(:publication, element: twin, state: 'completed', published_at: root.published_at)

        get '/api/v1/public/molecules', params: { per_page: 10 }

        expect(JSON.parse(response.body)['molecules'].pluck('sid')).to contain_exactly(samples.last.id, twin.id)
        expect(response.headers['X-Total']).to eq('2')
      end

      # ana_cnt is counted for the page's own sample ids; a row past page 1 must carry its own.
      it 'decorates the rows of page 2 with their own ana_cnt' do
        allow(RepoSearchConfig).to receive(:use_mv).and_return(false)
        create_list(:publication, 2, element_type: 'Container', parent: root)

        expect(page_two).to contain_exactly(a_hash_including('sid' => samples.first.id, 'ana_cnt' => 2))
      end

      # With use_mv, ana_cnt is the search view's, like the Ontologies filter: an analysis published
      # outside the view's live delta counts from the next snapshot refresh on.
      it 'takes ana_cnt from the search view with use_mv' do
        allow(RepoSearchConfig).to receive(:use_mv).and_return(true)
        create_list(:publication, 2, element_type: 'Container', parent: root)
        MvPublicationSearchSnapshot.refresh(concurrently: false)
        create(:publication, element_type: 'Container', parent: root)

        expect(page_two).to contain_exactly(a_hash_including('sid' => samples.first.id, 'ana_cnt' => 2))

        MvPublicationSearchSnapshot.refresh(concurrently: false)
        expect(page_two).to contain_exactly(a_hash_including('sid' => samples.first.id, 'ana_cnt' => 3))
      end
    end
  end

  describe 'GET /api/v1/public/publicElement' do
    it_behaves_like 'a listing capped at 100 per page', '/api/v1/public/publicElement'
    it_behaves_like 'a listing tolerating an out-of-range offset', '/api/v1/public/publicElement'

    context 'with molecules whose newest samples share a published_at' do
      let(:public_collection) do
        create(:collection, user_id: User.chemotion_user.id, label: 'Public Elements Fixture')
      end
      let(:molecule_ids) do
        Array.new(3) do
          sample = create(:sample)
          sample.collections << public_collection
          create(:publication, element: sample, state: 'completed', published_at: Time.zone.parse('2024-01-01'))
          sample.molecule_id
        end
      end

      before { allow(Collection).to receive(:public_collection_id).and_return(public_collection.id) }

      it 'pages them by molecule id' do
        molecule_ids
        pages = (1..3).map do |page|
          get '/api/v1/public/publicElement', params: { page: page, per_page: 1 }
          JSON.parse(response.body).pluck('id')
        end

        expect(pages.flatten).to eq(molecule_ids.sort.reverse)
      end
    end
  end

  # The preview modal picks its renderer from the blob's MIME type, so a
  # blanket octet-stream left every published PDF on the "Preview not
  # available" placeholder.
  describe 'GET /api/v1/public/download/attachment' do
    let(:analysis) { create(:container, container_type: 'analysis') }
    let(:dataset) { create(:container, container_type: 'dataset', parent: analysis) }
    let(:attachment) do
      create(:attachment, :with_pdf, attachable_id: dataset.id, attachable_type: 'Container')
    end

    before { create(:publication, element: analysis, element_type: 'Container', state: 'completed') }

    it "answers with the attachment's own content type" do
      get '/api/v1/public/download/attachment', params: { id: attachment.id }

      expect(response).to have_http_status(:ok)
      expect(response.headers['Content-Type']).to include('application/pdf')
    end

    it 'still forces a download for the download buttons sharing the endpoint' do
      get '/api/v1/public/download/attachment', params: { id: attachment.id }

      expect(response.headers['Content-Disposition']).to include('attachment')
    end
  end

  describe 'GET /api/v1/public/reactions' do
    it 'coerces per_page=0 instead of raising ZeroPerPageOperation' do
      get '/api/v1/public/reactions', params: { per_page: 0 }

      expect(response).to have_http_status(:ok)
      expect(response.headers['X-Per-Page']).to eq('10')
    end

    it_behaves_like 'a listing capped at 100 per page', '/api/v1/public/reactions'
    it_behaves_like 'a listing tolerating an out-of-range offset', '/api/v1/public/reactions'

    # Regression: `reset_pagination_page` counted through the decorative
    # `LEFT JOIN LATERAL ... ON true` embargo joins. They can neither add nor drop
    # a row, but the embargo one does an unindexed `ancestry LIKE '%/id/%'` per row,
    # so a crawler walking `page=20..30` pinned every Puma thread for minutes.
    # The endpoint now counts on a bare, row-filtering scope; these examples pin the
    # behaviour that count feeds: page clamping and the page contents themselves.
    context 'with published reactions in the public collection' do
      # `Collection.public_collection` prefers `find_by(id: ENV['PUBLIC_COLL_ID'])` and only
      # falls back to the label lookup. Factories keep pushing the collections sequence
      # forward (every user creates its own set), so that id can start existing halfway
      # through an example and the endpoint would then read a different collection than the
      # one the reactions were attached to. Pin the lookup for these examples.
      let(:public_collection) do
        create(:collection, user_id: User.chemotion_user.id, label: 'Public Reactions Fixture')
      end
      let(:reaction_ids) do
        Array.new(3) do |i|
          reaction = create(:reaction)
          reaction.collections << public_collection
          create(
            :publication,
            element: reaction,
            element_type: 'Reaction',
            state: 'completed',
            published_at: Time.zone.parse('2024-01-01') + i.days,
          )
          reaction.id
        end
      end
      let(:body) { JSON.parse(response.body)['reactions'] }

      before do
        allow(Collection).to receive(:public_collection).and_return(public_collection)
        reaction_ids
      end

      it 'returns the newest published reactions first on page 1' do
        get '/api/v1/public/reactions', params: { page: 1, per_page: 2 }

        expect(response).to have_http_status(:ok)
        expect(body.map { |r| r['id'] }).to eq(reaction_ids.last(2).reverse)
      end

      it 'returns the remaining reaction on page 2' do
        get '/api/v1/public/reactions', params: { page: 2, per_page: 2 }

        expect(response).to have_http_status(:ok)
        expect(body.map { |r| r['id'] }).to eq([reaction_ids.first])
      end

      it 'still skips the rows a positive offset pads' do
        get '/api/v1/public/reactions', params: { offset: 1 }

        expect(body.map { |r| r['id'] }).to eq(reaction_ids.first(2).reverse)
      end

      # Kaminari pads by `offset`, so those rows are on no page: 3 rows, offset 2 and per_page 2
      # leave a single page. Counting them kept page 2, which listed nothing.
      it 'resets a page that the offset pushes beyond the end back to page 1' do
        get '/api/v1/public/reactions', params: { page: 2, per_page: 2, offset: 2 }

        expect(response.headers['X-Page']).to eq('1')
        expect(body.map { |r| r['id'] }).to eq([reaction_ids.first])
      end

      # Rows with an equal published_at used to have no defined order, so two pages, each its own
      # query, could both list one of them and skip another.
      it 'pages reactions with an equal published_at by id' do
        Publication.where(element_type: 'Reaction', element_id: reaction_ids)
                   .update_all(published_at: Time.zone.parse('2024-01-01')) # rubocop:disable Rails/SkipsModelValidations
        pages = (1..3).map do |page|
          get '/api/v1/public/reactions', params: { page: page, per_page: 1 }
          JSON.parse(response.body)['reactions'].pluck('id')
        end

        expect(pages.flatten).to eq(reaction_ids.sort.reverse)
      end

      it 'resets a page beyond the end back to page 1' do
        get '/api/v1/public/reactions', params: { page: 22, per_page: 100 }

        expect(response).to have_http_status(:ok)
        expect(response.headers['X-Page']).to eq('1')
        expect(body.map { |r| r['id'] }).to match_array(reaction_ids)
      end

      it 'keeps the total count consistent with the paginated rows' do
        get '/api/v1/public/reactions', params: { page: 2, per_page: 2 }

        expect(response.headers['X-Total']).to eq(reaction_ids.size.to_s)
      end

      it 'still resets the page when the user label filter is applied' do
        Publication.find_by(element_type: 'Reaction', element_id: reaction_ids.first)
                   .update!(taggable_data: { 'user_labels' => [42] })

        get '/api/v1/public/reactions',
            params: { page: 9, per_page: 10, adv_type: 'Label', label_val: 42 }

        expect(response).to have_http_status(:ok)
        expect(response.headers['X-Page']).to eq('1')
        expect(body.map { |r| r['id'] }).to eq([reaction_ids.first])
      end

      # ana_cnt and embargo come from a lookup over the page's own ids, run after paging, so a row
      # past page 1 must still carry its own values. This guards that lookup, not the removal of the
      # paged query's laterals: they set the same values, so the example passes without it too.
      it 'decorates the rows of page 2 with their own ana_cnt and embargo' do
        allow(RepoSearchConfig).to receive(:use_mv).and_return(false)
        chemotion_id = User.chemotion_user.id
        published_elements = create(:collection, user_id: chemotion_id, label: 'Published Elements')
        embargo = create(:collection, user_id: chemotion_id, label: 'ABC_2024-01-01', parent: published_elements)
        Reaction.find(reaction_ids.first).collections << embargo
        root = Publication.find_by(element_type: 'Reaction', element_id: reaction_ids.first)
        create_list(:publication, 2, element_type: 'Container', parent: root)

        get '/api/v1/public/reactions', params: { page: 2, per_page: 2 }

        expect(body).to contain_exactly(
          a_hash_including('id' => reaction_ids.first, 'ana_cnt' => 2, 'embargo' => 'ABC_2024-01-01'),
        )
      end

      # With use_mv, ana_cnt is the search view's, like the Ontologies filter: an analysis published
      # outside the view's live delta counts from the next snapshot refresh on.
      it 'takes ana_cnt from the search view with use_mv' do
        allow(RepoSearchConfig).to receive(:use_mv).and_return(true)
        root = Publication.find_by(element_type: 'Reaction', element_id: reaction_ids.first)
        create_list(:publication, 2, element_type: 'Container', parent: root)
        MvPublicationSearchSnapshot.refresh(concurrently: false)
        create(:publication, element_type: 'Container', parent: root)
        page_two = lambda do
          get '/api/v1/public/reactions', params: { page: 2, per_page: 2 }
          JSON.parse(response.body)['reactions']
        end

        expect(page_two.call).to contain_exactly(a_hash_including('id' => reaction_ids.first, 'ana_cnt' => 2))

        MvPublicationSearchSnapshot.refresh(concurrently: false)
        expect(page_two.call).to contain_exactly(a_hash_including('id' => reaction_ids.first, 'ana_cnt' => 3))
      end
    end

    context 'with published scheme-only reactions' do
      let(:scheme_only_collection) do
        create(:collection, user_id: User.chemotion_user.id, label: 'Scheme-only reactions')
      end
      let(:reaction) { create(:reaction) }

      before do
        allow(Collection).to receive(:scheme_only_reactions_collection).and_return(scheme_only_collection)
        reaction.collections << scheme_only_collection
        create(:publication, element: reaction, element_type: 'Reaction', state: 'completed')
      end

      it 'resets a page beyond the end back to page 1' do
        get '/api/v1/public/reactions', params: { page: 30, per_page: 100, scheme_only: true }

        expect(response).to have_http_status(:ok)
        expect(response.headers['X-Page']).to eq('1')
        expect(JSON.parse(response.body)['reactions'].map { |r| r['id'] }).to eq([reaction.id])
      end
    end
  end

  # The Ontologies filter used to join publication_ontologies into the paged query, which
  # repeated an element once per matching analysis. The matching ids are now resolved beforehand:
  # from v_publication_search with RepoSearchConfig.use_mv, else from publication_ontologies.
  describe 'the Ontologies filter of /public/molecules and /public/reactions' do
    let(:ir) { 'CHMO:0000630 | infrared absorption spectroscopy (IR)' }
    let(:nmr) { 'CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)' }
    let(:public_collection) do
      create(:collection, user_id: User.chemotion_user.id, label: 'Public Ontologies Fixture')
    end
    let!(:ir_twice) { publish(create(:sample), ir, ir) }
    let!(:ir_and_nmr) { publish(create(:sample), ir, nmr) }
    let!(:ir_reaction) { publish(create(:reaction), ir, ir) }

    # Publishes `element` to the public collection with one analysis per kind. Published
    # before the view's live delta (6 h), so with use_mv it is read from the snapshot.
    def publish(element, *kinds)
      element.collections << public_collection
      root = create(:publication, element: element, published_at: 2.days.ago)
      kinds.each do |kind|
        analysis = create(:container, container_type: 'analysis', extended_metadata: { 'kind' => kind })
        create(:publication, element: analysis, parent: root, published_at: 2.days.ago)
      end
      element
    end

    def search(list, term)
      get "/api/v1/public/#{list}", params: { adv_flag: true, adv_type: 'Ontologies', adv_val: [term] }
      JSON.parse(response.body)[list]
    end

    before do
      allow(Collection).to receive_messages(public_collection: public_collection,
                                            public_collection_id: public_collection.id)
      # NMR only: must not match an IR search.
      publish(create(:sample), nmr)
      publish(create(:reaction), nmr)
    end

    shared_examples 'an Ontologies filter' do
      it 'lists each molecule with a matching analysis once' do
        expect(search('molecules', 'CHMO:0000630').pluck('sid')).to contain_exactly(ir_twice.id, ir_and_nmr.id)
        expect(response.headers['X-Total']).to eq('2')
      end

      it 'lists each reaction with a matching analysis once' do
        expect(search('reactions', 'CHMO:0000630').pluck('id')).to eq([ir_reaction.id])
        expect(response.headers['X-Total']).to eq('1')
      end

      it 'lists nothing for a term no analysis has', :aggregate_failures do
        expect(search('molecules', 'CHMO:0000470')).to be_empty
        expect(response.headers['X-Total']).to eq('0')
        expect(search('reactions', 'CHMO:0000470')).to be_empty
        expect(response.headers['X-Total']).to eq('0')
      end
    end

    context 'with use_mv' do
      before do
        allow(RepoSearchConfig).to receive(:use_mv).and_return(true)
        MvPublicationSearchSnapshot.refresh(concurrently: false)
      end

      it_behaves_like 'an Ontologies filter'

      # An analysis published before the view's live delta counts only from the next snapshot
      # refresh on, which tells the view apart from publication_ontologies.
      it 'takes the ids from the search view' do
        late = publish(create(:sample), ir)
        expect(search('molecules', 'CHMO:0000630').pluck('sid')).not_to include(late.id)

        MvPublicationSearchSnapshot.refresh(concurrently: false)
        expect(search('molecules', 'CHMO:0000630').pluck('sid')).to include(late.id)
      end
    end

    context 'without use_mv' do
      before { allow(RepoSearchConfig).to receive(:use_mv).and_return(false) }

      # The snapshot is not refreshed here, so these rows are only in publication_ontologies.
      it_behaves_like 'an Ontologies filter'
    end
  end

  # The Authors and Embargo filters joined their table into the listing, so an element matching two
  # selected values was listed twice. They now filter with a semi-join, as the Ontologies filter does.
  describe 'the Authors and Embargo filters of /public/molecules and /public/reactions' do
    let(:public_collection) do
      create(:collection, user_id: User.chemotion_user.id, label: 'Public Filter Fixture')
    end
    let(:bundles) { create_list(:collection, 2, user_id: User.chemotion_user.id) }
    let!(:sample) { publish(create(:sample)) }
    let!(:reaction) { publish(create(:reaction)) }

    # Publishes `element` with two creators, in the public collection and in both bundles.
    def publish(element)
      element.collections << public_collection
      bundles.each { |bundle| element.collections << bundle }
      create(:publication, element: element, taggable_data: { 'creators' => [{ 'id' => 7 }, { 'id' => 8 }] })
      element
    end

    def search(list, adv_type, adv_val)
      get "/api/v1/public/#{list}", params: { adv_flag: true, adv_type: adv_type, adv_val: adv_val }
      JSON.parse(response.body)[list]
    end

    before do
      allow(Collection).to receive_messages(public_collection: public_collection,
                                            public_collection_id: public_collection.id)
    end

    it 'lists an element matching two selected authors once', :aggregate_failures do
      expect(search('molecules', 'Authors', [7, 8]).pluck('sid')).to eq([sample.id])
      expect(response.headers['X-Total']).to eq('1')
      expect(search('reactions', 'Authors', [7, 8]).pluck('id')).to eq([reaction.id])
      expect(response.headers['X-Total']).to eq('1')
    end

    it 'lists an element in two selected embargo bundles once', :aggregate_failures do
      expect(search('molecules', 'Embargo', bundles.map(&:id)).pluck('sid')).to eq([sample.id])
      expect(response.headers['X-Total']).to eq('1')
      expect(search('reactions', 'Embargo', bundles.map(&:id)).pluck('id')).to eq([reaction.id])
      expect(response.headers['X-Total']).to eq('1')
    end

    it 'still lists nothing for an author with no publication', :aggregate_failures do
      expect(search('molecules', 'Authors', [9])).to be_empty
      expect(search('reactions', 'Authors', [9])).to be_empty
    end
  end

  # A published mixture lists its components on the publication page.
  describe 'GET /api/v1/public/molecule' do
    let(:public_collection) do
      create(:collection, user_id: User.chemotion_user.id, label: 'Public Mixture Fixture')
    end
    let(:component_molecule) { create(:molecule, iupac_name: 'ethanol') }
    let(:sample) { create(:sample, sample_type: Sample::SAMPLE_TYPE_MIXTURE) }
    let(:published) { JSON.parse(response.body)['published_samples'] }

    before do
      allow(Collection).to receive_messages(public_collection: public_collection,
                                            public_collection_id: public_collection.id)
      sample.collections << public_collection
      create(:publication, element: sample, element_type: 'Sample', state: 'completed',
                           taggable_data: { 'author_ids' => [] })
      create(:component, sample: sample, name: 'solvent', position: 0,
                         component_properties: { 'molecule_id' => component_molecule.id,
                                                 'material_group' => 'liquid', 'equivalent' => 2 })
    end

    it 'returns the mixture with its components' do
      get '/api/v1/public/molecule', params: { id: sample.molecule_id }

      expect(published).to contain_exactly(
        a_hash_including('sample_type' => 'Mixture',
                         'components' => [a_hash_including('name' => 'solvent', 'material_group' => 'liquid',
                                                           'molecule' => a_hash_including('iupac_name' => 'ethanol'))]),
      )
    end
  end

  # Regression: the molecule page's Authors filter interpolated adv_val into its SQL, and the
  # /^...$/ check accepted a value if any one of its lines matched, so a second line could append SQL.
  describe 'the Authors filter of /public/molecule' do
    let(:public_collection) do
      create(:collection, user_id: User.chemotion_user.id, label: 'Public Molecule Fixture')
    end
    let(:molecule) { create(:molecule) }
    let!(:by_seven) { publish(create(:sample, molecule: molecule), 7) }

    def publish(sample, author_id)
      sample.collections << public_collection
      create(:publication, element: sample, taggable_data: { 'creators' => [{ 'id' => author_id }] })
      sample
    end

    def molecule_page(adv_val)
      get '/api/v1/public/molecule', params: { id: molecule.id, adv_flag: true, adv_type: 'Authors', adv_val: adv_val }
    end

    before do
      allow(Collection).to receive_messages(public_collection: public_collection,
                                            public_collection_id: public_collection.id)
      publish(create(:sample, molecule: molecule), 8)
    end

    it 'lists the samples of the selected author' do
      molecule_page(['7'])

      expect(JSON.parse(response.body)['published_samples'].pluck('sample_id')).to eq([by_seven.id])
    end

    it 'refuses a value with a second line' do
      molecule_page(["999\n') OR ('a'='a"])

      expect(response).to have_http_status(:bad_request)
    end
  end

  # A published reaction lists the components of a mixture product.
  describe 'GET /api/v1/public/reaction' do
    let(:public_collection) do
      create(:collection, user_id: User.chemotion_user.id, label: 'Public Mixture Product Fixture')
    end
    let(:component_molecule) { create(:molecule, iupac_name: 'ethanol') }
    let(:reaction) { create(:reaction) }
    let(:product) { create(:sample, sample_type: Sample::SAMPLE_TYPE_MIXTURE) }

    before do
      allow(Collection).to receive_messages(public_collection: public_collection,
                                            public_collection_id: public_collection.id,
                                            scheme_only_reactions_collection: public_collection)
      reaction.collections << public_collection
      ReactionsProductSample.create!(reaction: reaction, sample: product)
      create(:publication, element: reaction, element_type: 'Reaction', state: 'completed',
                           review: { 'history' => [] })
      create(:component, sample: product, name: 'solvent', position: 0,
                         component_properties: { 'molecule_id' => component_molecule.id,
                                                 'material_group' => 'liquid', 'equivalent' => 2 })
    end

    it 'returns the mixture product with its components' do
      get '/api/v1/public/reaction', params: { id: reaction.id }

      products = JSON.parse(response.body)['products']
      expect(products).to contain_exactly(
        a_hash_including('components' => [a_hash_including('name' => 'solvent', 'material_group' => 'liquid',
                                                           'molecule' => a_hash_including('iupac_name' => 'ethanol'))]),
      )
    end

    it 'returns the components of a published version of the product' do
      version = create(:sample, sample_type: Sample::SAMPLE_TYPE_MIXTURE)
      create(:publication, element: version, element_type: 'Sample', state: 'completed',
                           taggable_data: { 'author_ids' => [] })
      create(:component, sample: version, name: 'solute', position: 0,
                         component_properties: { 'molecule_id' => component_molecule.id,
                                                 'material_group' => 'solid', 'equivalent' => 1 })
      product.tag.update!(taggable_data: (product.tag.taggable_data || {}).merge('versions' => [version.id]))

      get '/api/v1/public/reaction', params: { id: reaction.id }

      versions = JSON.parse(response.body)['products'].first['versions']
      expect(versions).to contain_exactly(
        a_hash_including('id' => version.id,
                         'components' => [a_hash_including('name' => 'solute', 'material_group' => 'solid',
                                                           'molecule' => a_hash_including('iupac_name' => 'ethanol'))]),
      )
    end
  end

  # Paginated entry list of an embargo bundle. Each entry carries its authors so
  # the list can show them without opening the entry.
  describe 'GET /api/v1/public/col_list' do
    let(:reviewer) { create(:person) }
    let(:bundle) { create(:collection, user_id: reviewer.id, label: 'Embargo bundle fixture') }
    let(:sample) { create(:sample) }
    let(:creators) do
      [
        { 'name' => 'Jonas Schäfer', 'givenName' => 'Jonas', 'familyName' => 'Schäfer' },
        { 'givenName' => 'Clara', 'familyName' => 'Adam' },
        { 'name' => '', 'givenName' => '', 'familyName' => '' },
      ]
    end
    let(:entry) do
      get '/api/v1/public/col_list', params: { collection_id: bundle.id }
      JSON.parse(response.body)['elements'].first
    end

    before do
      allow(User).to receive(:reviewer_ids).and_return([reviewer.id])
      allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(reviewer) # rubocop:disable RSpec/AnyInstance
      create(:publication, element: bundle, element_type: 'Collection', state: 'pending')
      sample.collections << bundle
      create(:publication, element: sample, element_type: 'Sample', state: 'pending',
                           taggable_data: { 'creators' => creators })
    end

    it "lists each entry's author names in their stored order, skipping blank ones" do
      expect(entry['authors']).to eq(['Jonas Schäfer', 'Clara Adam'])
    end

    context 'when the submission has no creators' do
      let(:creators) { nil }

      it 'returns an empty author list' do
        expect(entry['authors']).to eq([])
      end
    end
  end

  # Regression: `sample&.publication&.taggable_data['author_ids']` raised
  # NoMethodError ("undefined method `[]' for nil") whenever the sample had
  # no publication, or a publication whose taggable_data column was nil.
  # `&.dig(...)` short-circuits to nil instead, letting the `|| []` / `|| {}`
  # fallbacks in the `publication:` hash take over.
  describe 'GET /api/v1/public/dataset' do
    let(:sample) { create(:sample) }
    let(:dataset) { sample.container.analyses_container.create_analysis_with_dataset!(name: 'NMR') }
    let(:expected_defaults) do
      { 'author_ids' => [], 'creators' => [], 'affiliation_ids' => [], 'affiliations' => {}, 'published_at' => nil }
    end

    before do
      sample.collections << Collection.public_collection
    end

    context 'when the sample has no publication' do
      it 'returns the default publication hash instead of raising a 500' do
        get '/api/v1/public/dataset', params: { id: dataset.id }

        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)['publication']).to eq(expected_defaults)
      end
    end

    context 'when the publication exists but taggable_data is nil' do
      before do
        publication = create(:publication, element: sample, element_type: 'Sample')
        publication.update_columns(taggable_data: nil) # rubocop:disable Rails/SkipsModelValidations
      end

      it 'returns the default publication hash instead of raising a 500' do
        get '/api/v1/public/dataset', params: { id: dataset.id }

        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)['publication']).to eq(expected_defaults)
      end
    end

    context 'when the publication has taggable_data' do
      before do
        publication = create(:publication, element: sample, element_type: 'Sample')
        publication.update_columns( # rubocop:disable Rails/SkipsModelValidations
          taggable_data: { 'author_ids' => [1, 2], 'creators' => ['A'], 'published_at' => '2024-01-01' },
        )
      end

      it 'surfaces the stored values' do
        get '/api/v1/public/dataset', params: { id: dataset.id }

        expect(response).to have_http_status(:ok)
        publication = JSON.parse(response.body)['publication']
        expect(publication).to include('author_ids' => [1, 2], 'creators' => ['A'], 'published_at' => '2024-01-01')
      end
    end

    context 'when the sample has been deleted' do
      it 'answers as for an unpublished dataset instead of raising a 500' do
        dataset # build the tree before the sample goes
        sample.destroy

        get '/api/v1/public/dataset', params: { id: dataset.id }

        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)).to be_nil
      end
    end

    context 'when the container tree has no element' do
      it 'answers as for an unpublished dataset instead of raising a 500' do
        get '/api/v1/public/dataset', params: { id: create(:container).id }

        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)).to be_nil
      end
    end
  end

  # The welcome page links the last published sample to its page, which a product
  # of a scheme-only reaction does not have.
  describe 'GET /api/v1/public/last_published' do
    let(:submitter) { create(:person) }
    let(:sample) { create(:sample) }
    let(:product) { create(:sample) }

    before do
      create(:publication, element: sample, element_type: 'Sample', published_by: submitter.id,
                           published_at: 2.days.ago)
      create(:publication, element: product, element_type: 'Sample', published_by: submitter.id,
                           published_at: 1.day.ago, taggable_data: { 'scheme_only' => true })
    end

    it 'skips a newer product of a scheme-only reaction' do
      get '/api/v1/public/last_published'

      expect(JSON.parse(response.body).dig('last_published', 'sample', 'id')).to eq(sample.id)
    end
  end
end
