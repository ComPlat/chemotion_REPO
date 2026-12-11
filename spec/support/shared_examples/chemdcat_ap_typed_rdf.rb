# frozen_string_literal: true

require 'json/ld'

# A node without @type converts to an untyped RDF resource, and an @type the
# vendored context does not define is coined against @vocab as a class that
# does not exist in ChemDCAT-AP. Both only show up once the JSON-LD is turned
# into triples, so the check runs on the graph, not on the Ruby hash.
RSpec.shared_examples 'a fully typed ChemDCAT-AP graph' do
  let(:graph) do
    RDF::Graph.new.tap do |g|
      JSON::LD::API.toRdf(JSON.parse(result.to_json), documentLoader: JsonLd::ContextLoader.method(:call)) do |st|
        g << st
      end
    end
  end

  # Ontology terms given as rdf_type / type values (CHEBI, CHMO, RXNO, ...)
  # are classes, not instances, and may carry a title without being typed.
  let(:vocabulary_terms) do
    [RDF.type, RDF::URI('http://purl.org/dc/terms/type')].flat_map do |predicate|
      graph.query({ predicate: predicate }).map(&:object)
    end
  end

  it 'types every node it describes' do
    untyped = graph.subjects.to_a.uniq.reject do |subject|
      vocabulary_terms.include?(subject) || graph.query({ subject: subject, predicate: RDF.type }).any?
    end

    expect(untyped.map { |s| graph.query({ object: s }).first&.predicate.to_s }).to eq([])
  end

  # An identifier shared by a dataset and the reaction or activity it is about
  # merges the two into one node that carries both nodes' types.
  it 'keeps every dataset node a plain dcat:Dataset' do
    dataset = RDF::URI('http://www.w3.org/ns/dcat#Dataset')
    extra_types = graph.query({ predicate: RDF.type, object: dataset }).flat_map do |st|
      graph.query({ subject: st.subject, predicate: RDF.type }).map(&:object) - [dataset]
    end

    expect(extra_types.map(&:to_s)).to eq([])
  end

  it 'only uses classes the ChemDCAT-AP context defines' do
    vocab = 'https://w3id.org/nfdi-de/dcat-ap-plus/chemistry/'
    classes = graph.query({ predicate: RDF.type }).map { |st| st.object.to_s }.uniq

    expect(classes.select { |c| c.start_with?(vocab) }).to eq([])
  end
end
