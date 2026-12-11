import React, { useEffect, useState } from 'react';
import PropTypes from 'prop-types';
import {
  Alert, Badge, Button, Form, FormControl, FormGroup, Modal, Table,
} from 'react-bootstrap';
import TemplateAuthorsEditor from 'src/repo/generic/TemplateAuthorsEditor';
import TemplateContributorsEditor from 'src/repo/generic/TemplateContributorsEditor';
import TemplateReferencesEditor from 'src/repo/generic/TemplateReferencesEditor';
import { contributorsOf } from 'src/repo/generic/TemplatePeople';

const KLASS_LABEL = {
  element: 'Element',
  segment: 'Segment',
  dataset: 'Dataset',
};

// License options — kept in sync with the host's publish sample / reaction
// modals; values map to DataCite rights when the DOI is released.
const LICENSE_OPTIONS = ['CC BY-SA', 'CC BY', 'CC0', 'No License'];

const emptyPublication = () => ({
  title: '',
  description: '',
  authors: [],
  // DataCite contributors, named in their own editor — any number of them, each
  // with a contributorType. Not constrained to `authors`: a contributor need
  // not be one of them.
  contributors: [],
  // Works this template cites, as { doi, title }.
  references: [],
  license: 'CC BY',
});

// What the form edits. Templates saved before contributors became a list carry
// a single `contributor`; it is folded into the list so it is neither shown
// twice nor silently dropped on the next save.
const toDraft = (publication) => {
  const draft = { ...emptyPublication(), ...publication };
  draft.contributors = contributorsOf(publication);
  delete draft.contributor;
  return draft;
};

// Renders a date as YYYY-MM-DD; empty string for missing/invalid values.
const formatDate = (value) => {
  if (!value) return '';
  const d = new Date(value);
  if (Number.isNaN(d.getTime())) return '';
  const pad = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
};

const stateBadge = (state) => {
  if (!state || !state.doi) return <Badge bg="secondary">Not reserved</Badge>;
  if (state.doi.minted) {
    const date = formatDate(state.doi.minted_at);
    const version = state.doi.version ? `, Version ${state.doi.version}` : '';
    return <Badge bg="success">{`Released${date ? ` (${date})` : ''}${version}`}</Badge>;
  }
  const reservedVersion = state.doi.version ? `, Version ${state.doi.version}` : '';
  return <Badge bg="warning">{`Reserved${reservedVersion}`}</Badge>;
};

// DOI workflow (reserve / metadata / release) for a single LabIMotion template,
// opened from the per-row DOI button in the Designer grid. The host injects
// `fetcher` (the DOI API client) and `fetchCollaborations`, so this component
// stays free of any host-app fetcher import.
const TemplateDoiModal = ({
  type, klass, currentUser, show, onHide, fetcher, fetchCollaborations,
}) => {
  const [state, setState] = useState(null);
  const [draft, setDraft] = useState(emptyPublication());
  const [error, setError] = useState(null);
  const [busy, setBusy] = useState(false);
  const [versions, setVersions] = useState(null);
  const [selected, setSelected] = useState(0);

  const klassId = klass?.id;

  useEffect(() => {
    if (!show || !klassId || !fetcher) return;
    setBusy(true);
    setError(null);
    setState(null);
    setVersions(null);
    setDraft(emptyPublication());
    fetcher.fetchState(type, klassId)
      .then((body) => {
        setState(body);
        setDraft(toDraft((body && body.publication) || {}));
      })
      .catch((err) => setError(err.message))
      .finally(() => setBusy(false));
    // `fetcher` is expected to be a stable client; re-fetch on open/klass change.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [show, type, klassId]);

  const isMinted = !!(state && state.doi && state.doi.minted);
  const hasReserved = !!(state && state.doi);
  // A released DOI is read-only until the template moves to a new version,
  // at which point metadata becomes editable again and a new DOI can be reserved.
  const newVersionAvailable = !!(state && state.new_version_available);
  const frozen = isMinted && !newVersionAvailable;
  const canReserve = !hasReserved || newVersionAvailable;
  const reserveLabel = isMinted ? 'Reserve new version' : 'Reserve DOI';
  // The latest DOI is reserved but not yet released (a pending new version).
  const reservedPending = hasReserved && !isMinted;
  // The version of the most recently released (minted) DOI, if any.
  const releasedDoiVersion = (state && state.released_doi_version) || '';
  // The next DOI version: the pending reserved one if any, else the next
  // reservable version once the template has moved on.
  const nextDoiVersion = reservedPending
    ? (state.doi.version || '')
    : (newVersionAvailable ? ((state && state.next_doi_version) || '') : '');
  // The DOI version (next major integer): the existing DOI's, unless a new one
  // is about to be reserved (none yet, or a new template version is available).
  const doiVersion = (hasReserved && !newVersionAvailable)
    ? (state.doi.version || '')
    : ((state && state.next_doi_version) || '');

  const run = (promise) => {
    setBusy(true);
    setError(null);
    promise
      .then((body) => setState(body))
      .catch((err) => setError(err.message))
      .finally(() => setBusy(false));
  };

  const onSaveMetadata = () => run(fetcher.updatePublication(type, klassId, draft));
  const onReserve = () => run(fetcher.reserveDoi(type, klassId));
  const onRelease = () => run(fetcher.releaseDoi(type, klassId));

  const onPreviewXml = () => {
    setBusy(true);
    setError(null);
    fetcher.fetchMetadataXml(type, klassId)
      .then((list) => {
        setVersions(list);
        setSelected(list.length ? list.length - 1 : 0);
      })
      .catch((err) => setError(err.message))
      .finally(() => setBusy(false));
  };

  const versionLabel = (v) => `${v.version || '?'} — ${v.minted ? 'released' : 'reserved'} (${v.full_doi})`;
  const current = versions && versions[selected];

  return (
    <>
    <Modal show={show} onHide={onHide} size="xl" centered>
      <Modal.Header closeButton>
        <Modal.Title>
          {`DOI for ${KLASS_LABEL[type] || type} template: ${klass?.label || klass?.name || ''}`}
          {' '}
          {stateBadge(state)}
        </Modal.Title>
      </Modal.Header>
      <Modal.Body>
        {error ? <Alert variant="danger">{error}</Alert> : null}

        <FormGroup className="mb-3">
          <Form.Label>Title</Form.Label>
          <FormControl
            type="text"
            value={draft.title || ''}
            disabled={frozen || busy}
            onChange={(e) => setDraft({ ...draft, title: e.target.value })}
          />
        </FormGroup>
        <FormGroup className="mb-3">
          <Form.Label>Description</Form.Label>
          <FormControl
            as="textarea"
            rows={3}
            value={draft.description || ''}
            disabled={frozen || busy}
            onChange={(e) => setDraft({ ...draft, description: e.target.value })}
          />
        </FormGroup>
        <FormGroup className="mb-3">
          <Form.Label>Authors</Form.Label>
          <TemplateAuthorsEditor
            authors={draft.authors || []}
            currentUser={currentUser}
            disabled={frozen || busy}
            fetchCollaborations={fetchCollaborations}
            onChange={(authors) => setDraft((d) => ({ ...d, authors }))}
          />
        </FormGroup>
        <FormGroup className="mb-3">
          <Form.Label>Contributors</Form.Label>
          <TemplateContributorsEditor
            contributors={draft.contributors || []}
            authors={draft.authors || []}
            currentUser={currentUser}
            disabled={frozen || busy}
            fetchCollaborations={fetchCollaborations}
            onChange={(contributors) => setDraft((d) => ({ ...d, contributors }))}
          />
        </FormGroup>
        <FormGroup className="mb-3">
          <Form.Label>References</Form.Label>
          <TemplateReferencesEditor
            references={draft.references || []}
            disabled={frozen || busy}
            onChange={(references) => setDraft((d) => ({ ...d, references }))}
          />
        </FormGroup>
        <FormGroup className="mb-3">
          <Form.Label>License</Form.Label>
          <Form.Select
            value={draft.license || ''}
            disabled={frozen || busy}
            onChange={(e) => setDraft({ ...draft, license: e.target.value })}
          >
            {draft.license && !LICENSE_OPTIONS.includes(draft.license) ? (
              <option value={draft.license}>{draft.license}</option>
            ) : null}
            {LICENSE_OPTIONS.map((opt) => (
              <option key={opt} value={opt}>{opt}</option>
            ))}
          </Form.Select>
        </FormGroup>
        <FormGroup className="mb-3">
          <Form.Label>Versions</Form.Label>
          <Table size="sm" borderless className="mb-1" style={{ maxWidth: '480px' }}>
            <tbody>
              <tr>
                <td className="text-muted">Released DOI version</td>
                <td>
                  {releasedDoiVersion
                    ? <Badge bg="success">{releasedDoiVersion}</Badge>
                    : <span className="text-muted">—</span>}
                </td>
              </tr>
              <tr>
                <td className="text-muted">Next DOI version</td>
                <td>
                  {nextDoiVersion
                    ? <Badge bg="warning">{nextDoiVersion}</Badge>
                    : <span className="text-muted">—</span>}
                  {reservedPending ? (
                    <span className="text-muted ms-2">reserved — pending release</span>
                  ) : null}
                  {!reservedPending && newVersionAvailable ? (
                    <span className="text-muted ms-2">a new version can be reserved</span>
                  ) : null}
                </td>
              </tr>
              <tr>
                <td className="text-muted">Current template version</td>
                <td>{klass?.version || '—'}</td>
              </tr>
            </tbody>
          </Table>
          <Form.Text className="text-muted">
            Each DOI is published as the next major version of the template.
          </Form.Text>
        </FormGroup>

        {hasReserved ? (
          <p>
            <strong>DOI:</strong>
            {' '}
            <a
              href={`https://dx.doi.org/${state.doi.full_doi}`}
              target="_blank"
              rel="noopener noreferrer"
            >
              <code>{state.doi.full_doi}</code>
            </a>
          </p>
        ) : null}

        {state && state.template_url ? (
          <p>
            <a href={state.template_url} target="_blank" rel="noopener noreferrer">
              Open template in the Template Hub
            </a>
          </p>
        ) : null}

        {newVersionAvailable ? (
          <Alert variant="info" className="mb-0">
            {`A new major template version is available. Reserve DOI version ${doiVersion} for it, then release.`}
          </Alert>
        ) : null}
        {frozen ? (
          <Alert variant="secondary" className="mb-0">
            This DOI has been released and is read-only. Revise the template to a new
            major version to publish a new DOI.
          </Alert>
        ) : null}
      </Modal.Body>
      <Modal.Footer className="justify-content-start gap-2">
        <Button variant="primary" disabled={frozen || busy} onClick={onSaveMetadata}>Save metadata</Button>
        <Button variant="warning" disabled={!canReserve || busy} onClick={onReserve}>{reserveLabel}</Button>
        <Button variant="success" disabled={!hasReserved || isMinted || busy} onClick={onRelease}>Release DOI</Button>
        <Button variant="outline-info" disabled={!hasReserved || busy} onClick={onPreviewXml}>
          Preview metadata XML
        </Button>
        <Button variant="outline-secondary" className="ms-auto" onClick={onHide}>Close</Button>
      </Modal.Footer>
    </Modal>
    <Modal show={versions !== null} onHide={() => setVersions(null)} size="lg" centered>
      <Modal.Header closeButton>
        <Modal.Title>DataCite metadata XML</Modal.Title>
      </Modal.Header>
      <Modal.Body>
        {versions && versions.length === 0 ? (
          <p className="text-muted mb-0">No DOI has been reserved yet.</p>
        ) : null}
        {versions && versions.length > 0 ? (
          <>
            {versions.length > 1 ? (
              <FormGroup className="mb-2">
                <Form.Label>Version</Form.Label>
                <Form.Select value={selected} onChange={(e) => setSelected(Number(e.target.value))}>
                  {versions.map((v, i) => (
                    <option key={v.full_doi} value={i}>{versionLabel(v)}</option>
                  ))}
                </Form.Select>
              </FormGroup>
            ) : null}
            <p className="text-muted">
              This is the metadata sent to DataCite for the selected DOI version.
            </p>
            <pre className="bg-light border rounded p-2" style={{ maxHeight: '60vh', overflow: 'auto' }}>
              {current ? current.xml : ''}
            </pre>
          </>
        ) : null}
      </Modal.Body>
      <Modal.Footer>
        <Button variant="outline-secondary" onClick={() => setVersions(null)}>Close</Button>
      </Modal.Footer>
    </Modal>
    </>
  );
};

TemplateDoiModal.propTypes = {
  type: PropTypes.oneOf(['element', 'segment', 'dataset']).isRequired,
  klass: PropTypes.shape({
    id: PropTypes.number,
    name: PropTypes.string,
    label: PropTypes.string,
  }),
  // eslint-disable-next-line react/forbid-prop-types
  currentUser: PropTypes.object,
  show: PropTypes.bool.isRequired,
  onHide: PropTypes.func.isRequired,
  // DOI API client: { fetchState, updatePublication, reserveDoi, releaseDoi, fetchMetadataXml }.
  // Accept a class with static methods (typeof === 'function', e.g.
  // LabimotionDoiFetcher) as well as a plain object client.
  // eslint-disable-next-line react/forbid-prop-types
  fetcher: PropTypes.oneOfType([PropTypes.object, PropTypes.func]).isRequired,
  // Forwarded to TemplateAuthorsEditor; resolves to { authors: [...] }.
  fetchCollaborations: PropTypes.func,
};

TemplateDoiModal.defaultProps = {
  klass: null,
  currentUser: null,
  fetchCollaborations: null,
};

export default TemplateDoiModal;
