import React, { useState, useCallback } from 'react';
import PropTypes from 'prop-types';
import {
  Modal, Button, Badge, Table,
} from 'react-bootstrap';
import LicenseIcon from 'src/repo/chemrepo/LicenseIcon';
import { PersonList, contributorsOf, hasPerson } from 'src/repo/generic/TemplatePeople';

// Reusable styles
const styles = {
  triggerButton: {
    marginLeft: '5px',
  },
};

// Renders a date as YYYY-MM-DD; empty string for missing/invalid values.
const formatDate = (value) => {
  if (!value) return '';
  const d = new Date(value);
  if (Number.isNaN(d.getTime())) return '';
  const pad = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
};

// Copies text to the clipboard, briefly swapping the button title for feedback.
const copyToClipboard = (text, event, successMessage = 'Copied!') => {
  event.stopPropagation();
  const { currentTarget } = event;
  navigator.clipboard
    .writeText(text)
    .then(() => {
      const originalTitle = currentTarget.title;
      currentTarget.title = successMessage;
      setTimeout(() => {
        currentTarget.title = originalTitle;
      }, 2000);
    })
    .catch((err) => console.error('Failed to copy to clipboard:', err));
};

const DoiLink = ({ doi, url }) => (
  <a href={url} target="_blank" rel="noopener noreferrer" title="Resolve DOI">
    <code>{doi}</code>
  </a>
);

DoiLink.propTypes = {
  doi: PropTypes.string.isRequired,
  url: PropTypes.string.isRequired,
};

const CopyDoiButton = ({ doi }) => (
  <Button
    onClick={(e) => copyToClipboard(doi, e, 'DOI copied!')}
    title="Copy DOI"
    size="sm"
    style={{ marginLeft: '5px' }}
  >
    <i className="fa fa-clipboard" aria-hidden="true" />
  </Button>
);

CopyDoiButton.propTypes = {
  doi: PropTypes.string.isRequired,
};

// Read-only modal showing the released DOI + publication metadata of a single
// template, opened from the DOI column in the LabIMotion Template Hub grid.
const RepoGenericDoiModal = ({ info, name }) => {
  const [show, setShow] = useState(false);
  const handleShow = useCallback(() => setShow(true), []);
  const handleHide = useCallback(() => setShow(false), []);

  const publication = info.publication || {};
  const authors = (publication.authors || []).filter(hasPerson);
  // Named apart from the authors — a contributor need not be one of them.
  const contributors = contributorsOf(publication);
  const references = (publication.references || []).filter((r) => r && r.doi);
  const license = publication.license || 'CC-BY-4.0';
  const versions = info.versions || [];
  const latestDoi = versions.length ? versions[versions.length - 1].doi : info.doi;

  return (
    <>
      <Button
        onClick={handleShow}
        style={styles.triggerButton}
        title="View DOI metadata"
        size="sm"
        variant="outline-info"
      >
        <i className="fa fa-info-circle" aria-hidden="true" />
        &nbsp;Metadata
      </Button>

      <Modal show={show} onHide={handleHide} size="xl">
        <Modal.Header closeButton>
          <Modal.Title>
            DOI metadata
            {name ? ` — ${name}` : ''}
          </Modal.Title>
        </Modal.Header>
        <Modal.Body>
          <p>
            <strong>DOI:</strong>
            {' '}
            <DoiLink doi={info.doi} url={info.doi_url} />
            <CopyDoiButton doi={info.doi} />
            {' '}
            {info.version ? <Badge bg="success">{`Version ${info.version}`}</Badge> : null}
          </p>
          {publication.title ? (
            <p>
              <strong>Title:</strong>
              {' '}
              {publication.title}
            </p>
          ) : null}
          {publication.description ? (
            <p>
              <strong>Description:</strong>
              {' '}
              {publication.description}
            </p>
          ) : null}
          {authors.length ? (
            <div className="mb-3">
              <strong>Authors:</strong>
              <PersonList people={authors} />
            </div>
          ) : null}
          {contributors.length ? (
            <div className="mb-3">
              <strong>Contributors:</strong>
              <PersonList people={contributors} withRole />
            </div>
          ) : null}
          {references.length ? (
            <div className="mb-3">
              <strong>References:</strong>
              <ul className="list-unstyled mb-0">
                {references.map((reference) => (
                  <li key={reference.doi}>
                    <DoiLink doi={reference.doi} url={`https://dx.doi.org/${reference.doi}`} />
                    {reference.title ? ` — ${reference.title}` : ''}
                  </li>
                ))}
              </ul>
            </div>
          ) : null}
          <p>
            <strong>License:</strong>
            {' '}
            <LicenseIcon license={license} hasCoAuthors={authors.length > 1} />
            <span className="ms-2">{license}</span>
          </p>
          {info.minted_at ? (
            <p>
              <strong>Released:</strong>
              {' '}
              {formatDate(info.minted_at)}
            </p>
          ) : null}

          {versions.length > 0 ? (
            <>
              <hr />
              <strong>All DOI versions</strong>
              <Table size="sm" className="mt-2">
                <thead>
                  <tr>
                    <th>Version</th>
                    <th>DOI</th>
                    <th>Released</th>
                    <th aria-label="Copy DOI" />
                  </tr>
                </thead>
                <tbody>
                  {versions.map((v) => {
                    const isLatest = v.doi === latestDoi;
                    return (
                      <tr key={v.doi} className={isLatest ? 'table-success' : undefined}>
                        <td>
                          {v.version}
                          {isLatest ? <Badge bg="success" className="ms-2">latest</Badge> : null}
                        </td>
                        <td><DoiLink doi={v.doi} url={v.doi_url} /></td>
                        <td>{formatDate(v.minted_at)}</td>
                        <td><CopyDoiButton doi={v.doi} /></td>
                      </tr>
                    );
                  })}
                </tbody>
              </Table>
            </>
          ) : null}

          {info.template_url ? (
            <p className="mb-0">
              <a href={info.template_url} target="_blank" rel="noopener noreferrer">
                Open template in the Template Hub
              </a>
            </p>
          ) : null}
        </Modal.Body>
        <Modal.Footer>
          <Button variant="warning" onClick={handleHide}>Close</Button>
        </Modal.Footer>
      </Modal>
    </>
  );
};

RepoGenericDoiModal.propTypes = {
  info: PropTypes.shape({
    doi: PropTypes.string,
    doi_url: PropTypes.string,
    version: PropTypes.string,
    next_doi_version: PropTypes.string,
    template_version: PropTypes.string,
    minted_at: PropTypes.string,
    template_url: PropTypes.string,
    publication: PropTypes.shape({}),
    versions: PropTypes.arrayOf(PropTypes.shape({})),
  }).isRequired,
  name: PropTypes.string,
};

RepoGenericDoiModal.defaultProps = {
  name: '',
};

export default RepoGenericDoiModal;