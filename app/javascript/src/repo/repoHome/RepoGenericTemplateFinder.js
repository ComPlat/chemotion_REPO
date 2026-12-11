import React, {
  useState, useEffect, useMemo, useCallback, useRef,
} from 'react';
import PropTypes from 'prop-types';
import {
  Form, Row, Col, Card, Badge, Alert, Spinner, Button,
} from 'react-bootstrap';
import { GenInterface } from 'chem-generic-ui';
import { cloneDeep } from 'lodash';
import GenericBaseFetcher from 'src/fetchers/GenericBaseFetcher';
import LabimotionTemplateBrowseFetcher from 'src/fetchers/LabimotionTemplateBrowseFetcher';
import { capitalizeFirstLetter } from 'src/repo/chemrepo/format-utils';
import LicenseIcon from 'src/repo/chemrepo/LicenseIcon';
import RepoGenericTemplateComment from 'src/repo/repoHome/RepoGenericTemplateComment';
import { PersonList, contributorsOf, hasPerson } from 'src/repo/generic/TemplatePeople';
import Utils from 'src/utilities/Functions';

const TYPES = [
  { id: 'element', label: 'Generic Element' },
  { id: 'segment', label: 'Generic Segment' },
  { id: 'dataset', label: 'Generic Dataset' },
];

const recordId = (item) => (item ? item.identifier || item.uuid : '');
const templateName = (item) => (item ? item.label || item.name || recordId(item) : '') || '';

// Keeps a GenInterface render failure from blanking the whole card.
class ExampleBoundary extends React.Component {
  constructor(props) {
    super(props);
    this.state = { failed: false };
  }

  static getDerivedStateFromError() {
    return { failed: true };
  }

  componentDidCatch(error) {
    console.error('Template example failed to render:', error);
  }

  render() {
    const { failed } = this.state;
    const { children } = this.props;
    if (failed) {
      return <span className="text-muted">The example could not be rendered for this version.</span>;
    }
    return children;
  }
}

ExampleBoundary.propTypes = { children: PropTypes.node };
ExampleBoundary.defaultProps = { children: null };

// GenInterface edits `generic` in place and hands it back through fnChange, so
// the form re-renders only when that lands in state. It works on a copy: the
// example's input must not reach the release that Download exports.
const TemplateExample = ({ templateRow, release }) => {
  const [generic, setGeneric] = useState(() => ({
    ...cloneDeep(templateRow),
    properties_release: cloneDeep(release),
    properties: cloneDeep(release),
  }));
  const onChange = useCallback((updated) => setGeneric({ ...updated }), []);
  return (
    <GenInterface
      generic={generic}
      fnChange={onChange}
      isPreview={false}
      isActiveWF={false}
      fnNavi={() => {}}
    />
  );
};

TemplateExample.propTypes = {
  templateRow: PropTypes.shape({}).isRequired,
  release: PropTypes.shape({}).isRequired,
};

// en-CA locale renders dates as YYYY-MM-DD.
const formatDate = (value) => (value ? new Date(value).toLocaleDateString('en-CA') : '');

// Timestamp suffix for downloaded files (YYYY-MM-DD_HH-MM-SS).
const dateStamp = () => {
  const d = new Date();
  const pad = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`
    + `_${pad(d.getHours())}-${pad(d.getMinutes())}-${pad(d.getSeconds())}`;
};

// Downloads a template's properties_release as a pretty-printed JSON file (same
// format as the hub grid's per-row download).
const downloadTemplate = (properties, filename) => {
  const href = `data:text/json;charset=utf-8,${encodeURIComponent(JSON.stringify(properties, null, 2))}`;
  Utils.downloadFile({ contents: href, name: `${filename}_${dateStamp()}.json` });
};

// Downloads the DOI's DataCite (kernel-4) metadata as an XML file.
const downloadDoiMetadata = (xml, filename) => {
  const href = `data:application/xml;charset=utf-8,${encodeURIComponent(xml)}`;
  Utils.downloadFile({ contents: href, name: `${filename}_${dateStamp()}.xml` });
};

// Maps a template version to the DOI version that covers it. A DOI is published
// per major release: X.0 -> X, and later minor revisions X.y -> X+1. Sub-1.0 and
// unversioned templates map to the first DOI (v1). So 0.x..1.0 -> 1,
// 1.1..2.0 -> 2, 2.1..3.0 -> 3, ...
const doiVersionForTemplateVersion = (version) => {
  const parts = String(version || '').split('.');
  const major = parseInt(parts[0], 10) || 0;
  const minor = parseInt(parts[1], 10) || 0;
  if (major === 0) return 1;
  if (minor === 0) return major;
  return major + 1;
};

// Copies text to the clipboard, briefly swapping the button title for feedback.
const copyToClipboard = (text, event, message = 'Copied!') => {
  event.stopPropagation();
  const { currentTarget } = event;
  navigator.clipboard
    .writeText(text)
    .then(() => {
      const original = currentTarget.title;
      currentTarget.title = message;
      setTimeout(() => { currentTarget.title = original; }, 2000);
    })
    .catch((e) => console.error('Failed to copy to clipboard:', e));
};

// A definition-list row, skipped entirely when the value is empty.
const InfoRow = ({ label, children }) => {
  if (children === null || children === undefined || children === '') return null;
  return (
    <Row className="mb-1">
      <Col xs={3} className="text-muted">{label}</Col>
      <Col xs={9}>{children}</Col>
    </Row>
  );
};

InfoRow.propTypes = {
  label: PropTypes.string.isRequired,
  children: PropTypes.node,
};

InfoRow.defaultProps = {
  children: null,
};

// Template Hub tab: pick a type, a template, then a release version, and the one
// matching template is shown with its full info and its example rendered inline.
const RepoGenericTemplateFinder = () => {
  // One-time deep-link preselection from the URL (set by a DOI landing page):
  // ?type=finder&kind=<type>&id=<identifier>&version=<version>
  const deepLink = useRef(null);
  if (deepLink.current === null) {
    const p = new URLSearchParams(window.location.search);
    const kind = ['element', 'segment', 'dataset'].includes(p.get('kind')) ? p.get('kind') : '';
    const id = (kind && p.get('id')) || '';
    const version = (id && p.get('version')) || '';
    deepLink.current = {
      kind, id, version, pendingId: !!id, pendingVersion: !!version,
    };
  }

  const [type, setType] = useState(deepLink.current.kind);
  const [templates, setTemplates] = useState([]);
  const [identifier, setIdentifier] = useState('');
  const [versionsData, setVersionsData] = useState(null);
  const [versionKey, setVersionKey] = useState('');
  const [error, setError] = useState(null);
  const [loadingTemplates, setLoadingTemplates] = useState(false);
  const [loadingVersions, setLoadingVersions] = useState(false);

  // Load the templates of the selected type (for the name/label dropdown).
  // Resets on type change are done in the change handlers, so a deep-link
  // selection set after the fetch is not wiped by this effect.
  useEffect(() => {
    if (!type) { setTemplates([]); return undefined; }

    let active = true;
    setLoadingTemplates(true);
    setError(null);
    GenericBaseFetcher.open(`list?klass=${capitalizeFirstLetter(type)}Klass&with_props=true`, 'GET')
      .then((res) => {
        if (!active) return;
        setTemplates((res && res.list) || []);
        if (deepLink.current.pendingId && type === deepLink.current.kind) {
          setIdentifier(deepLink.current.id);
          deepLink.current.pendingId = false;
        }
      })
      .catch((e) => active && setError(e.message))
      .finally(() => active && setLoadingTemplates(false));
    return () => { active = false; };
  }, [type]);

  // Load the released versions of the selected template.
  useEffect(() => {
    if (!type || !identifier) { setVersionsData(null); return undefined; }

    let active = true;
    setLoadingVersions(true);
    setError(null);
    LabimotionTemplateBrowseFetcher.fetchVersions(type, identifier)
      .then((body) => {
        if (!active) return;
        setVersionsData(body);
        const list = (body && body.versions) || [];
        if (deepLink.current.pendingVersion && deepLink.current.version) {
          setVersionKey(deepLink.current.version);
          deepLink.current.pendingVersion = false;
        } else if (list.length) {
          setVersionKey(list[0].version); // default to the latest
        }
      })
      .catch((e) => active && setError(e.message))
      .finally(() => active && setLoadingVersions(false));
    return () => { active = false; };
  }, [type, identifier]);

  const templateRow = useMemo(
    () => templates.find((t) => recordId(t) === identifier) || null,
    [templates, identifier],
  );
  const versions = useMemo(() => (versionsData && versionsData.versions) || [], [versionsData]);
  const selectedVersion = useMemo(
    () => versions.find((v) => v.version === versionKey) || null,
    [versions, versionKey],
  );

  const summary = useMemo(() => (versionsData && versionsData.template) || null, [versionsData]);

  // The DOI (if any) whose version covers the selected template version.
  const dois = useMemo(() => (versionsData && versionsData.dois) || [], [versionsData]);
  const applicableDoiVersion = selectedVersion
    ? doiVersionForTemplateVersion(selectedVersion.version) : null;
  const applicableDoi = useMemo(() => {
    if (applicableDoiVersion === null) return null;
    return dois.find((d) => String(d.version) === String(applicableDoiVersion)) || null;
  }, [dois, applicableDoiVersion]);

  // DOI publication metadata shown next to the DOI: the metadata the applicable
  // DOI version was released with, so switching versions switches what is shown.
  // DOIs released before per-version snapshots were kept carry none, and the
  // template-level metadata stands in for them.
  const publication = useMemo(
    () => (applicableDoi && applicableDoi.publication)
      || (versionsData && versionsData.publication)
      || {},
    [applicableDoi, versionsData],
  );
  const authors = useMemo(
    () => (publication.authors || []).filter(hasPerson),
    [publication],
  );
  // Named apart from the authors — a contributor need not be one of them.
  const contributors = useMemo(() => contributorsOf(publication), [publication]);
  const references = useMemo(
    () => (publication.references || []).filter((r) => r && r.doi),
    [publication],
  );
  const hasPublication = !!(publication.title || publication.description || authors.length
    || contributors.length || references.length || publication.license);

  const onTypeChange = useCallback((e) => {
    setType(e.target.value);
    setIdentifier('');
    setVersionsData(null);
    setVersionKey('');
  }, []);
  const onTemplateChange = useCallback((e) => {
    setIdentifier(e.target.value);
    setVersionsData(null);
    setVersionKey('');
  }, []);
  const onVersionChange = useCallback((e) => setVersionKey(e.target.value), []);

  const onDownload = useCallback(() => {
    if (!selectedVersion) return;
    const label = templateName(summary || templateRow) || identifier;
    const name = `Generic_${capitalizeFirstLetter(type)}_Template_${label}_v${selectedVersion.version}`;
    downloadTemplate(selectedVersion.properties_release || {}, name);
  }, [summary, templateRow, selectedVersion, type, identifier]);

  const onDownloadDoiMetadata = useCallback(() => {
    if (!applicableDoi || !applicableDoi.xml) return;
    const label = templateName(summary || templateRow) || identifier;
    downloadDoiMetadata(applicableDoi.xml, `${label}_DOI_v${applicableDoi.version}_metadata`);
  }, [applicableDoi, summary, templateRow, identifier]);

  // The info card shows as soon as a version is picked; the example renders
  // separately so a missing/failed example never hides the DOI and metadata.
  const ready = !!(type && identifier && selectedVersion);

  return (
    <div style={{ width: '100%' }}>
      <h3 style={{ marginBottom: '20px' }}>Find a Template</h3>
      <p className="text-muted">
        Select a template type, a template, and a release version to view that exact
        template with its example.
      </p>

      {error ? <Alert variant="danger">{error}</Alert> : null}

      <Row className="mb-3">
        <Col md={4} className="mb-2">
          <Form.Label>1. Template type</Form.Label>
          <Form.Select value={type} onChange={onTypeChange}>
            <option value="">Select type…</option>
            {TYPES.map((t) => (
              <option key={t.id} value={t.id}>{t.label}</option>
            ))}
          </Form.Select>
        </Col>
        <Col md={4} className="mb-2">
          <Form.Label>2. Template name / label</Form.Label>
          <Form.Select
            value={identifier}
            onChange={onTemplateChange}
            disabled={!type || loadingTemplates}
          >
            <option value="">
              {loadingTemplates ? 'Loading…' : (templates.length ? 'Select template…' : 'No released templates')}
            </option>
            {templates.map((t) => (
              <option key={recordId(t)} value={recordId(t)}>{templateName(t)}</option>
            ))}
          </Form.Select>
        </Col>
        <Col md={4} className="mb-2">
          <Form.Label>3. Release version</Form.Label>
          <Form.Select
            value={versionKey}
            onChange={onVersionChange}
            disabled={!identifier || loadingVersions || !versions.length}
          >
            <option value="">
              {loadingVersions ? 'Loading…' : (versions.length ? 'Select version…' : '—')}
            </option>
            {versions.map((v) => (
              <option key={v.version} value={v.version}>
                {`v${v.version}${v.released_at ? ` (released ${formatDate(v.released_at)})` : ''}`}
              </option>
            ))}
          </Form.Select>
        </Col>
      </Row>

      {loadingVersions ? <Spinner animation="border" size="sm" /> : null}

      {ready ? (
        <Card>
          <Card.Header className="d-flex justify-content-between align-items-center">
            <span>
              <strong>{templateName(summary || templateRow)}</strong>
              {' '}
              <Badge bg="success">{`v${selectedVersion.version}`}</Badge>
            </span>
            <span className="d-flex gap-1">
              <Button
                size="sm"
                variant="primary"
                onClick={onDownload}
                title={`Download this template (v${selectedVersion.version})`}
              >
                <i className="fa fa-download" aria-hidden="true" />
                &nbsp;Download
              </Button>
              <RepoGenericTemplateComment
                type={type}
                identifier={summary?.identifier || summary?.uuid || identifier}
                name={templateName(summary || templateRow)}
                version={String(selectedVersion.version)}
              />
            </span>
          </Card.Header>
          <Card.Body>
            <InfoRow label="Type">{capitalizeFirstLetter(type)}</InfoRow>
            <InfoRow label="Name">{summary?.name}</InfoRow>
            <InfoRow label="Label">{summary?.label}</InfoRow>
            <InfoRow label="Description">{summary?.desc}</InfoRow>
            {type === 'element' ? <InfoRow label="Prefix">{summary?.klass_prefix}</InfoRow> : null}
            {type === 'segment' && summary?.element_klass ? (
              <InfoRow label="Belongs to">
                {summary.element_klass.label}
                {' '}
                <i className={summary.element_klass.icon_name} aria-hidden="true" />
              </InfoRow>
            ) : null}
            <InfoRow label="Version">{selectedVersion.version}</InfoRow>
            <InfoRow label="Released at">{formatDate(selectedVersion.released_at)}</InfoRow>
            <InfoRow label="Identifier">
              <code>{summary?.identifier || identifier}</code>
            </InfoRow>
            <InfoRow label="DOI">
              {applicableDoi ? (
                <span>
                  <a
                    href={applicableDoi.doi_url}
                    target="_blank"
                    rel="noopener noreferrer"
                    title="Resolve DOI"
                  >
                    <code>{applicableDoi.doi}</code>
                  </a>
                  <Button
                    size="sm"
                    variant="outline-secondary"
                    className="ms-2"
                    title="Copy DOI"
                    onClick={(e) => copyToClipboard(applicableDoi.doi, e, 'DOI copied!')}
                  >
                    <i className="fa fa-clipboard" aria-hidden="true" />
                  </Button>
                  {applicableDoi.xml ? (
                    <Button
                      size="sm"
                      variant="outline-secondary"
                      className="ms-2"
                      title="Download DOI metadata (DataCite XML)"
                      onClick={onDownloadDoiMetadata}
                    >
                      <i className="fa fa-download" aria-hidden="true" />
                      &nbsp;Metadata XML
                    </Button>
                  ) : null}
                </span>
              ) : (
                <span className="text-muted">No DOI published for this version</span>
              )}
            </InfoRow>

            {applicableDoi && hasPublication ? (
              <>
                <hr />
                <strong>DOI metadata</strong>
                <div className="mt-2">
                  <InfoRow label="Title">{publication.title}</InfoRow>
                  <InfoRow label="Description">{publication.description}</InfoRow>
                  <InfoRow label="Authors">
                    {authors.length ? <PersonList people={authors} /> : null}
                  </InfoRow>
                  <InfoRow label="Contributors">
                    {contributors.length ? <PersonList people={contributors} withRole /> : null}
                  </InfoRow>
                  <InfoRow label="References">
                    {references.length ? (
                      <ul className="list-unstyled mb-0">
                        {references.map((reference) => (
                          <li key={reference.doi}>
                            <a
                              href={`https://dx.doi.org/${reference.doi}`}
                              target="_blank"
                              rel="noopener noreferrer"
                            >
                              <code>{reference.doi}</code>
                            </a>
                            {reference.title ? ` — ${reference.title}` : ''}
                          </li>
                        ))}
                      </ul>
                    ) : null}
                  </InfoRow>
                  <InfoRow label="License">
                    {publication.license ? (
                      <span>
                        <LicenseIcon license={publication.license} hasCoAuthors={authors.length > 1} />
                        <span className="ms-2">{publication.license}</span>
                      </span>
                    ) : null}
                  </InfoRow>
                </div>
              </>
            ) : null}

            <hr />
            <h5>Example</h5>
            <div style={{ border: '1px solid #ddd', borderRadius: '4px', padding: '10px' }}>
              {templateRow && selectedVersion ? (
                // Keyed so a version switch starts a fresh example (and clears a failure).
                <ExampleBoundary key={`${identifier}-${selectedVersion.version}`}>
                  <TemplateExample
                    templateRow={templateRow}
                    release={selectedVersion.properties_release || {}}
                  />
                </ExampleBoundary>
              ) : (
                <span className="text-muted">Example unavailable for this version.</span>
              )}
            </div>
          </Card.Body>
        </Card>
      ) : null}
    </div>
  );
};

export default RepoGenericTemplateFinder;
