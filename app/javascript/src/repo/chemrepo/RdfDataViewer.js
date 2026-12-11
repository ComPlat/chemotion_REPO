import React, { useState } from 'react';
import PropTypes from 'prop-types';
import { Button, ButtonToolbar, Alert } from 'react-bootstrap';
import PublicFetcher from 'src/repo/fetchers/PublicFetcher';

// RDF format configurations
const RDF_FORMATS = {
  json: {
    ext: 'json',
    label: 'JSON-LD (.json)',
    fetcher: (type, id) =>
      PublicFetcher.getRDF('jsonld', type, id, {
        responseType: 'jsonld',
        errorPrefix: 'Error fetching JSON-LD',
      }),
    downloader: (type, id) => PublicFetcher.downloadRDF('jsonld', type, id),
    formatData: data => JSON.stringify(data, null, 2),
  },
  ttl: {
    ext: 'ttl',
    label: 'Turtle (.ttl)',
    fetcher: (type, id) =>
      PublicFetcher.getRDF('turtle', type, id, {
        responseType: 'text',
        errorPrefix: 'Error fetching RDF Turtle',
      }),
    downloader: (type, id) => PublicFetcher.downloadRDF('turtle', type, id),
    formatData: data => data,
  },
  nt: {
    ext: 'nt',
    label: 'N-Triples (.nt)',
    fetcher: (type, id) =>
      PublicFetcher.getRDF('ntriples', type, id, {
        responseType: 'text',
        errorPrefix: 'Error fetching RDF N-Triples',
      }),
    downloader: (type, id) => PublicFetcher.downloadRDF('ntriples', type, id),
    formatData: data => data,
  },
};

// ChemDCAT-AP format configurations. Only JSON-LD has a view endpoint; the
// Turtle serialisation is download-only on the API side. These endpoints are
// keyed by publication id, so the handlers receive it as their id.
const CHEMDCAT_FORMATS = {
  jsonld: {
    ext: 'jsonld',
    label: 'ChemDCAT-AP JSON-LD (.jsonld)',
    fetcher: (_type, pid) => PublicFetcher.getChemDcat(pid),
    downloader: (_type, pid) => PublicFetcher.downloadChemDcat('jsonld', pid),
    formatData: (data) => JSON.stringify(data, null, 2),
  },
  ttl: {
    ext: 'ttl',
    label: 'ChemDCAT-AP Turtle (.ttl)',
    downloader: (_type, pid) => PublicFetcher.downloadChemDcat('turtle', pid),
  },
};

// ChemDCAT-AP models an analysis dataset or a reaction. A Sample publication
// has no canonical top-level dataset class and the API answers 422, so the
// controls are not offered for it.
const CHEMDCAT_TYPES = ['container', 'reaction'];

const RDF_FAMILY = {
  title: 'RDF',
  formats: RDF_FORMATS,
  unsupportedHint:
    'RDF conversion is only available for Sample and Reaction publications. ' +
    'Other publication types are not yet supported.',
};

const CHEMDCAT_FAMILY = {
  title: 'ChemDCAT-AP',
  byPublicationId: true,
  formats: CHEMDCAT_FORMATS,
  unsupportedHint:
    'ChemDCAT-AP is only available for Analysis and Reaction publications. ' +
    'A Sample publication has no ChemDCAT-AP dataset class.',
};

/**
 * RdfDataViewer component provides buttons to view/download publication
 * metadata as RDF and, for analyses and reactions, as ChemDCAT-AP
 */
const RdfDataViewer = ({ type, id, pid }) => {
  const [rdf, setRdf] = useState({ data: null, format: null, title: null });
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState(null);

  // ChemDCAT-AP endpoints take the publication id, the RDF ones the element id.
  const idFor = (family) => (family.byPublicationId ? pid : id);

  const fetchRdfData = async (family, formatKey) => {
    setLoading(true);
    setError(null);
    try {
      const format = family.formats[formatKey];
      const data = await format.fetcher(type, idFor(family));
      setRdf({
        data: format.formatData(data),
        format: format.ext,
        title: family.title,
      });
    } catch (err) {
      setError({ message: err.message, hint: family.unsupportedHint });
      setRdf({ data: null, format: null, title: null });
    } finally {
      setLoading(false);
    }
  };

  const downloadRdf = (family, formatKey) => {
    try {
      family.formats[formatKey].downloader(type, idFor(family));
    } catch (err) {
      setError({ message: err.message, hint: family.unsupportedHint });
    }
  };

  // Helper function to render buttons for a given family and action. Formats
  // without a handler for that action (e.g. view of ChemDCAT-AP Turtle) are
  // skipped rather than rendered as dead buttons.
  const renderButtons = (family, action, actionText) => {
    const isDownload = actionText === 'Download';
    const handlerKey = isDownload ? 'downloader' : 'fetcher';
    const formatKeys = Object.keys(family.formats).filter(
      (formatKey) => family.formats[formatKey][handlerKey],
    );

    return (
      <ButtonToolbar>
        {formatKeys.map((formatKey) => {
          const format = family.formats[formatKey];
          return (
            <Button
              variant="primary"
              key={`${family.title}-${formatKey}`}
              onClick={() => action(family, formatKey)}
              disabled={!isDownload && loading}
            >
              {isDownload ? `Download ${format.label}` : format.label}
            </Button>
          );
        })}
      </ButtonToolbar>
    );
  };

  const renderFamily = (family) => (
    <>
      <div className="mb-3">
        <h5>
          <b>Download {family.title} Files:</b>
        </h5>
        {renderButtons(family, downloadRdf, 'Download')}
      </div>

      <div className="mb-3">
        <h5>
          <b>View {family.title} Data:</b>
        </h5>
        {renderButtons(family, fetchRdfData, 'View')}
      </div>
    </>
  );

  return (
    <div>
      {renderFamily(RDF_FAMILY)}

      {CHEMDCAT_TYPES.includes(type) && pid && (
        <>
          <hr />
          {renderFamily(CHEMDCAT_FAMILY)}
        </>
      )}

      <br />

      {loading && (
        <Alert variant="info">
          Loading RDF data...
          <i className="fa fa-spinner fa-pulse fa-fw" />
        </Alert>
      )}

      {error && (
        <Alert variant="danger">
          <strong>Error:</strong> {error.message}
          {(error.message.includes('400') || error.message.includes('422')) && (
            <div>
              <small>Note: {error.hint}</small>
            </div>
          )}
        </Alert>
      )}

      {rdf.data && (
        <div>
          <h5>
            {rdf.title} Data ({rdf.format}):
          </h5>
          <pre
            style={{
              background: '#f5f5f5',
              padding: '10px',
              border: '1px solid #ddd',
              maxHeight: '400px',
              overflow: 'auto',
              fontSize: '12px',
              whiteSpace: 'pre-wrap',
              wordWrap: 'break-word',
            }}
          >
            {rdf.data}
          </pre>
        </div>
      )}
    </div>
  );
};

RdfDataViewer.propTypes = {
  type: PropTypes.string.isRequired,
  id: PropTypes.number.isRequired,
  pid: PropTypes.oneOfType([PropTypes.number, PropTypes.string]),
};

RdfDataViewer.defaultProps = {
  pid: null,
};

export default RdfDataViewer;
