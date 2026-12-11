# frozen_string_literal: true

module JsonLd
  # JSON-LD document loader that resolves the contexts we vendor ourselves from
  # disk instead of over HTTP.
  #
  # The emitted JSON-LD keeps its public `@context` URL so consumers dereference
  # the canonical document, but converting that JSON-LD to RDF in-process must
  # not make the app issue a (blocking, potentially self-referential) HTTP
  # request inside the request cycle — and it 404s until the route is deployed.
  #
  # Anything not vendored locally falls through to the gem's default loader, so
  # behaviour for every other context is unchanged.
  module ContextLoader
    LOCAL_CONTEXTS = {
      JsonLd::ChemDcatApService::CONTEXT_URL =>
        Rails.root.join('app/services/json_ld/contexts/chem_dcat_ap.context.jsonld'),
    }.freeze

    module_function

    def local_path_for(url)
      LOCAL_CONTEXTS[url.to_s]
    end

    # Matches the json-ld gem's documentLoader signature.
    def call(url, **options, &block)
      path = local_path_for(url)
      return JSON::LD::API.documentLoader(url, **options, &block) if path.nil?

      document = JSON::LD::API::RemoteDocument.new(
        File.read(path),
        documentUrl: url.to_s,
        contentType: 'application/ld+json',
      )
      block ? yield(document) : document
    end

    def to_proc
      method(:call).to_proc
    end
  end
end
