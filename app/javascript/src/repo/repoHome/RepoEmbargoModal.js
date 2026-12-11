import React, { useState } from 'react';
import PropTypes from 'prop-types';
import {
  Button,
  ButtonToolbar,
  Badge,
  Modal,
  OverlayTrigger,
  Tab,
  Tabs,
  Tooltip,
} from 'react-bootstrap';
import { AffiliationMap } from 'src/repo/repoHome/RepoReviewCommon';
import Utils from 'src/utilities/Functions';
import {
  AffiliationList,
  AuthorList,
  ContributorInfo,
  DownloadMetadataBtn
} from 'src/repo/repoHome/RepoCommon';

const Doi = (props) => {
  const { type, id, doi } = props;
  const title = `${type} DOI:`.replace(/(^\w)/g, m => m.toUpperCase());
  const data = (
    <span className="gap-2">
      <Button key={`${type}-jumbtn-${id}`} variant="link" onClick={() => { window.location = `https://dx.doi.org/${doi}`; }}>{doi}</Button>
      <DownloadMetadataBtn type={type} id={id} />
      <OverlayTrigger placement="bottom" overlay={<Tooltip id="tip_clipboard">copy to clipboard</Tooltip>}>
        <Button onClick={() => { navigator.clipboard.writeText(`https://dx.doi.org/${doi}`); }} size="xsm" className="ms-1" variant="outline-dark">
          <i className="fa fa-clipboard" aria-hidden="true" />
        </Button>
      </OverlayTrigger>
    </span>
  );
  return (
    <h5>
      <b>{title} </b>
      {data}
    </h5>
  );
};

const metadataUrl = (elementType, elementId) => (
  `/api/v1/public/metadata/download?type=${elementType.toLowerCase()}&id=${elementId}`
);

const MetadataContent = ({ metadata }) => (
  <div style={{ maxHeight: '50vh', overflow: 'auto', whiteSpace: 'pre', backgroundColor: 'black', color: 'white', fontFamily: 'monospace' }}>
    {metadata}
  </div>
);

const MetadataModal = ({ showModal, label, metadata, onCloseFn, elementId, elementType }) => {
  const contentUrl = metadataUrl(elementType, elementId);
  return (
    <div>
      <Modal
        show={showModal}
        centered
        size="xl"
        onHide={onCloseFn}
      >
        <Modal.Header closeButton>
          <Modal.Title><h4>Embargo: {label}</h4></Modal.Title>
        </Modal.Header>
        <Modal.Body style={{ overflow: 'auto' }}>
          <MetadataContent metadata={metadata} />
        </Modal.Body>
        <Modal.Footer className="justify-content-start">
          <Button variant="secondary" onClick={onCloseFn}>Close</Button>
          <Button variant="primary" onClick={() => Utils.downloadFile({ contents: contentUrl })}>Download</Button>
        </Modal.Footer>
      </Modal>
    </div>
  );
};

MetadataModal.propTypes = {
  elementId: PropTypes.number.isRequired,
  elementType: PropTypes.string.isRequired
};

const DoiLink = ({ type, id, doi }) => (
  <span className="d-inline-flex align-items-center gap-1">
    <Button
      variant="link"
      className="p-0 text-start"
      onClick={() => { window.location = `https://dx.doi.org/${doi}`; }}
    >
      {doi}
    </Button>
    <DownloadMetadataBtn type={type} id={id} />
    <OverlayTrigger
      placement="bottom"
      overlay={<Tooltip id={`tip_clipboard_${type}_${id}`}>copy to clipboard</Tooltip>}
    >
      <Button
        onClick={() => { navigator.clipboard.writeText(`https://dx.doi.org/${doi}`); }}
        size="xsm"
        variant="outline-dark"
      >
        <i className="fa fa-clipboard" aria-hidden="true" />
      </Button>
    </OverlayTrigger>
  </span>
);

// One row per submission with its DOI and its own licence. element_licenses lists
// every submission, scheme-only reactions included (they have no registered DOI);
// element_dois leaves those out.
// A bundle not refreshed since element_licenses was added (such as one released
// before) has only element_dois: no labels, no licences.
const submissionRows = (elementLicenses, elementDois) => {
  const key = (e) => `${e.element_type}_${e.element_id}`;
  const doiMap = new Map((elementDois || []).map((e) => [key(e), e.doi]));
  const rows = (elementLicenses || []).map((e) => ({ ...e, doi: e.doi || doiMap.get(key(e)) }));
  const listed = new Set(rows.map(key));
  (elementDois || []).filter((e) => !listed.has(key(e))).forEach((e) => rows.push({ ...e }));
  return rows;
};

const SubmissionTable = ({ elementLicenses, elementDois }) => {
  const rows = submissionRows(elementLicenses, elementDois);
  const hasLicenses = Array.isArray(elementLicenses);
  if (rows.length === 0) {
    return (<div className="text-muted fst-italic mt-1 small">No submissions</div>);
  }
  return (
    <table className="table table-sm mb-0 align-middle">
      <thead>
        <tr>
          {hasLicenses && <th>Submission</th>}
          <th>Type</th>
          <th>DOI</th>
          {hasLicenses && <th>Licence</th>}
        </tr>
      </thead>
      <tbody>
        {rows.map((row) => (
          <tr key={`${row.element_type}_${row.element_id}`}>
            {hasLicenses && <td>{row.label || row.element_id}</td>}
            <td>{row.element_type}</td>
            <td>
              {row.scheme_only && <span className="text-muted">(scheme-only reaction)</span>}
              {!row.scheme_only && row.doi && <DoiLink type={row.element_type} id={row.element_id} doi={row.doi} />}
              {!row.scheme_only && !row.doi && <span className="text-muted">-</span>}
            </td>
            {hasLicenses && <td>{row.license || <span className="text-muted">-</span>}</td>}
          </tr>
        ))}
      </tbody>
    </table>
  );
};

const InfoContent = ({ selectEmbargo }) => {
  const tag = (selectEmbargo && selectEmbargo.taggable_data) || {};
  const affiliationMap = AffiliationMap(tag.affiliation_ids, tag.affiliations);
  const doi = tag.col_doi || '';
  const isPublished = true;
  const author_ids = tag.author_ids || [];
  const id = (selectEmbargo && selectEmbargo.element_id) || 0;

  return (
    <>
      <div className="bg-light p-3 border-bottom">
        <div className="mb-2">
          <ContributorInfo contributor={tag.contributors} affiliationMap={affiliationMap} />
        </div>

        <div className="mb-2 fs-6">
          <span className="fw-bold me-2">Author{author_ids.length > 1 ? 's' : ''}:</span>
          <AuthorList creators={tag.creators} affiliationMap={affiliationMap} affiliations={tag.affiliations} contributor={tag.contributors} />
        </div>

        <div className="mb-0 text-muted small">
          <AffiliationList
            affiliations={tag.affiliations}
            affiliationMap={affiliationMap}
            rorMap={tag.rors}
          />
        </div>

        <div className="mt-2 p-2 bg-white border rounded shadow-sm">
          <Doi type="collection" id={id} doi={doi} isPublished={isPublished} />
          {tag.license && (
            <div className="fs-6">
              <i className="fa fa-creative-commons me-1" aria-hidden="true" />
              <span className="fw-bold me-2">Licence:</span>
              {tag.license}
              <span className="text-muted small ms-2">
                (the most restrictive licence of the submissions; fixed once released)
              </span>
            </div>
          )}
        </div>
      </div>

      <div className="p-3" style={{ maxHeight: '45vh', overflowY: 'auto' }}>
        <h6 className="mb-2 border-bottom pb-1 text-secondary fw-bold">Submissions</h6>
        <SubmissionTable elementLicenses={tag.element_licenses} elementDois={tag.element_dois} />
      </div>
    </>
  );
};

const InfoModal = ({ showModal, selectEmbargo, onCloseFn, editable=false }) => {
  const la =  selectEmbargo && selectEmbargo.taggable_data && selectEmbargo.taggable_data.label;

  return (
    <Modal show={showModal} size="xl" centered onHide={onCloseFn}>
      <Modal.Header closeButton>
        <Modal.Title>
          Embargo: {la}
        </Modal.Title>
      </Modal.Header>
      <Modal.Body className="p-0">
        <InfoContent selectEmbargo={selectEmbargo} />
      </Modal.Body>
      <Modal.Footer className="bg-light py-1 justify-content-start">
        <Button variant="secondary" onClick={onCloseFn}>Close</Button>
      </Modal.Footer>
    </Modal>
  );
};

// Info., DOIs and the raw metadata used to be two separate toolbar buttons;
// they are one button now, with a tab per view.
const InfoMetadataModal = ({
  showModal, selectEmbargo, metadata, onCloseFn, elementId, elementType,
}) => {
  const la = selectEmbargo && selectEmbargo.taggable_data && selectEmbargo.taggable_data.label;
  const contentUrl = metadataUrl(elementType, elementId);
  const [tabKey, setTabKey] = useState('info');

  return (
    <Modal show={showModal} size="xl" centered onHide={onCloseFn}>
      <Modal.Header closeButton>
        <Modal.Title>
          Embargo: {la}
        </Modal.Title>
      </Modal.Header>
      <Modal.Body className="p-0">
        <Tabs
          id="embargo-info-metadata-tabs"
          className="px-3 pt-2"
          activeKey={tabKey}
          onSelect={k => setTabKey(k || 'info')}
          mountOnEnter
        >
          <Tab eventKey="info" title="Info. and DOIs">
            <InfoContent selectEmbargo={selectEmbargo} />
          </Tab>
          <Tab eventKey="metadata" title="Metadata">
            <div className="p-3">
              <MetadataContent metadata={metadata} />
            </div>
          </Tab>
        </Tabs>
      </Modal.Body>
      <Modal.Footer className="bg-light py-1 justify-content-start">
        <Button variant="secondary" onClick={onCloseFn}>Close</Button>
        {tabKey === 'metadata' && (
          <Button variant="primary" onClick={() => Utils.downloadFile({ contents: contentUrl })}>
            Download
          </Button>
        )}
      </Modal.Footer>
    </Modal>
  );
};

InfoMetadataModal.propTypes = {
  elementId: PropTypes.number.isRequired,
  elementType: PropTypes.string.isRequired
};

export { MetadataModal, InfoModal, InfoMetadataModal };
