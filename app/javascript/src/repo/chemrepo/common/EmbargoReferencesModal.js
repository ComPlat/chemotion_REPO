import React, { useEffect, useState } from 'react';
import PropTypes from 'prop-types';
import {
  Alert,
  Badge,
  Button,
  Card,
  Form,
  Modal,
  OverlayTrigger,
  Spinner,
  Table,
  Tooltip,
} from 'react-bootstrap';
import EmbargoFetcher from 'src/repo/fetchers/EmbargoFetcher';
import Literature from 'src/models/Literature';
import DeleteConfirmBtn from 'src/repo/others/DeleteConfirmBtn';
import {
  Citation,
  LiteralType,
  LiteratureInput,
} from 'src/apps/mydb/elements/details/literature/LiteratureCommon';
import {
  CitationType,
  CitationTypeMap,
} from 'src/apps/mydb/elements/details/literature/CitationType';
import {
  emptyReferenceForm,
  isDoiReady,
  isManualReady,
  lookupDoi,
  referencePayload,
} from 'src/repo/chemrepo/AddRefToPublication';

const plural = (n, word) => `${n} ${word}${n === 1 ? '' : 's'}`;
const sameSubmission = (a, b) => a.id === b.id && a.type === b.type;
const submissionLabel = (sub) => sub.title || `${sub.type} ${sub.id}`;

// A DOI typed in but not looked up yet still identifies the reference.
const draftOf = (form) =>
  !form.doi && isDoiReady(form) ? { ...form, doi: form.doi_isbn } : form;

// The type a reference is offered under: the one the bundle already agrees on, if any.
const currentType = (ref) =>
  ref.litypes.length === 1 && CitationType.includes(ref.litypes[0])
    ? ref.litypes[0]
    : null;

const listNames = (subs) => {
  const names = subs.slice(0, 10).map(submissionLabel);
  if (subs.length > 10) names.push(`+${subs.length - 10} more`);
  return names.join(', ');
};

// Maintains the references of every submission in an embargo bundle at once. The bundle has no
// references of its own: what is listed here is the union of its submissions' references
// (Repo::EmbargoReferences), and every change is written to each submission.
function EmbargoReferencesModal({
  collectionId,
  bundleLabel,
  disabled,
  compact,
  canEdit,
  onChanged,
}) {
  const [show, setShow] = useState(false);
  const [data, setData] = useState(null);
  const [busy, setBusy] = useState(false);
  const [result, setResult] = useState(null);
  const [form, setForm] = useState(emptyReferenceForm(''));
  const [rowTypes, setRowTypes] = useState({});

  useEffect(() => {
    if (!show || !collectionId) return;
    setData(null);
    EmbargoFetcher.fetchBundleReferences(collectionId).then((res) => {
      if (res.error) setResult(res);
      else setData(res);
    });
  }, [show, collectionId]);

  const submissions = data?.submissions || [];
  const editable = submissions.filter((sub) => sub.editable);

  const handleClose = () => {
    if (busy) return;
    setShow(false);
    setResult(null);
    setRowTypes({});
    setForm(emptyReferenceForm(''));
  };

  // Every change answers with the refreshed list, so it replaces the one on screen.
  const run = (request) => {
    setBusy(true);
    setResult(null);
    return request.then((res) => {
      setBusy(false);
      setResult(res);
      if (res.error) return false;
      setData({ references: res.references, submissions: res.submissions });
      setRowTypes({});
      if (onChanged) onChanged();
      return true;
    });
  };

  const handleInputChange = (field, event) => {
    const { value } = event.target;
    setForm((prev) => ({ ...prev, [field]: value }));
  };

  const handleLookup = async () => {
    setBusy(true);
    setResult(null);
    try {
      setForm(await lookupDoi(form));
    } catch (err) {
      setResult({
        error: `Could not fetch metadata for DOI ${form.doi_isbn}.`,
      });
    }
    setBusy(false);
  };

  const handleAdd = () => {
    run(
      EmbargoFetcher.applyBundleReference(
        collectionId,
        referencePayload(draftOf(form)),
      ),
    ).then((ok) => {
      if (ok) setForm(emptyReferenceForm(''));
    });
  };

  const selectedType = (ref) =>
    rowTypes[ref.id] || currentType(ref) || CitationType[0];

  // Whether "apply to all" would change anything: a submission that can still be edited lacks the
  // reference, or cites it under another type than the one selected.
  const needsApply = (ref) => {
    const litype = selectedType(ref);
    return editable.some((sub) => {
      const cited = ref.elements.find((el) => sameSubmission(el, sub));
      return (
        !cited || cited.litypes.length !== 1 || cited.litypes[0] !== litype
      );
    });
  };

  // The submissions a removal would take the reference off.
  const removable = (ref) =>
    ref.elements.filter((el) =>
      editable.some((sub) => sameSubmission(el, sub)),
    );

  const handleApply = (ref) => {
    run(
      EmbargoFetcher.applyBundleReference(collectionId, {
        id: ref.id,
        litype: selectedType(ref),
      }),
    );
  };

  const handleRemove = (ref) =>
    run(EmbargoFetcher.removeBundleReference(collectionId, ref.id));

  const renderResult = () => {
    if (!result) return null;
    if (result.error)
      return (
        <Alert variant="danger" className="mb-2">
          {result.error}
        </Alert>
      );

    const skipped = result.skipped || [];
    return (
      <Alert
        variant={skipped.length > 0 ? 'warning' : 'success'}
        className="mb-2"
      >
        <div>{result.message}</div>
        {skipped.length > 0 && (
          <div className="mt-2 small">
            Left untouched because their DOI metadata is already being
            registered:
            <ul className="mb-0">
              {skipped.map((el) => (
                <li key={`skipped_${el.type}_${el.id}`}>
                  {el.type} {submissionLabel(el)} ({el.state})
                </li>
              ))}
            </ul>
          </div>
        )}
      </Alert>
    );
  };

  const renderAddForm = () => {
    if (!canEdit) return null;

    const draft = draftOf(form);
    return (
      <Card className="mb-3 shadow-sm border-0">
        <Card.Header className="bg-info text-white py-2 fw-bold">
          <i className="fa fa-plus me-2" />
          Add a reference to all submissions
        </Card.Header>
        <Card.Body>
          {/* Inputs take the width, buttons keep their natural size. */}
          <div className="d-flex gap-2 align-items-center mb-2">
            <div className="flex-grow-1">
              <LiteratureInput
                literature={form}
                handleInputChange={handleInputChange}
                field="doi_isbn"
                readOnly={busy}
                placeholder="DOI: 10.... or http://dx.doi.org/10..."
              />
            </div>
            <Button
              variant="outline-primary"
              className="text-nowrap"
              disabled={!isDoiReady(form) || busy}
              onClick={handleLookup}
            >
              <i className="fa fa-search me-1" />
              Look up DOI
            </Button>
          </div>
          <div className="d-flex gap-2 mb-2">
            <div className="flex-grow-1">
              <LiteratureInput
                literature={form}
                handleInputChange={handleInputChange}
                field="title"
                readOnly={busy}
                placeholder="Title..."
              />
            </div>
            <div className="w-50">
              <LiteratureInput
                literature={form}
                handleInputChange={handleInputChange}
                field="url"
                readOnly={busy}
                placeholder="URL..."
              />
            </div>
          </div>
          {draft.title && (
            <div className="mb-2 small">
              <Citation literature={new Literature(draft)} />
            </div>
          )}
          <div className="d-flex gap-2 align-items-center">
            <div className="flex-grow-1">
              <LiteralType
                val={form.litype}
                handleInputChange={handleInputChange}
                disabled={busy}
              />
            </div>
            <Button
              variant="primary"
              className="text-nowrap"
              disabled={!isManualReady(draft) || busy}
              onClick={handleAdd}
            >
              <i className="fa fa-plus me-1" />
              {`Add to ${plural(editable.length, 'submission')}`}
            </Button>
          </div>
        </Card.Body>
      </Card>
    );
  };

  const renderCoverage = (ref) => {
    const cited = submissions.filter((sub) =>
      ref.elements.some((el) => sameSubmission(el, sub)),
    );
    const missing = submissions.filter((sub) => !cited.includes(sub));
    const tip = (
      <Tooltip id={`ref_coverage_${ref.id}`}>
        <div>{`Cited by: ${listNames(cited) || '-'}`}</div>
        {missing.length > 0 && <div>{`Missing on: ${listNames(missing)}`}</div>}
      </Tooltip>
    );
    // Plain text, not a badge: it is a count to hover for details, not something to click.
    return (
      <OverlayTrigger placement="top" overlay={tip}>
        <span
          className={`text-nowrap ${missing.length === 0 ? 'text-success' : 'text-muted'}`}
          style={{ cursor: 'help', borderBottom: '1px dotted' }}
        >
          {missing.length === 0 && <i className="fa fa-check me-1" />}
          {`${cited.length} of ${submissions.length}`}
        </span>
      </OverlayTrigger>
    );
  };

  const renderType = (ref) => {
    const mixed = ref.litypes.length > 1;
    const label = mixed
      ? 'mixed'
      : CitationTypeMap[ref.litypes[0]]?.short || 'uncategorized';
    if (!canEdit) return <span className="text-nowrap">{label}</span>;

    return (
      <>
        <Form.Select
          size="sm"
          value={selectedType(ref)}
          disabled={busy}
          onChange={(ev) =>
            setRowTypes((prev) => ({ ...prev, [ref.id]: ev.target.value }))
          }
        >
          {CitationType.map((key) => (
            <option key={key} value={key}>
              {CitationTypeMap[key].short}
            </option>
          ))}
        </Form.Select>
        {mixed && (
          <small className="text-warning">
            types differ between submissions
          </small>
        )}
      </>
    );
  };

  const renderActions = (ref) => {
    const removeFrom = removable(ref).length;
    const applyTip = (
      <Tooltip id={`ref_apply_${ref.id}`}>
        Cite this reference on every submission, as the selected type
      </Tooltip>
    );
    return (
      <div className="d-flex gap-1 justify-content-end">
        <OverlayTrigger placement="top" overlay={applyTip}>
          <span>
            <Button
              size="sm"
              variant="primary"
              className="text-nowrap"
              disabled={busy || !needsApply(ref)}
              onClick={() => handleApply(ref)}
            >
              Apply to all
            </Button>
          </span>
        </OverlayTrigger>
        {removeFrom > 0 && (
          <DeleteConfirmBtn
            label={`this reference from ${plural(removeFrom, 'submission')}`}
            onClickYes={() => handleRemove(ref)}
            tipPlacement="left"
          />
        )}
      </div>
    );
  };

  const renderList = () => {
    if (!data) {
      return (
        <div className="p-3 text-center">
          <Spinner animation="border" size="sm" />
        </div>
      );
    }
    if (data.references.length === 0) {
      return (
        <div className="p-3 text-center text-muted fst-italic">
          No submission cites a reference yet.
        </div>
      );
    }

    return (
      <Table responsive hover size="sm" className="mb-0 align-middle">
        {/* width 1% + nowrap: the count and action columns shrink to their content. */}
        <thead>
          <tr>
            <th className="ps-3">Reference</th>
            <th style={{ width: '12rem' }}>Type</th>
            <th className="text-center text-nowrap" style={{ width: '1%' }}>
              Submissions
            </th>
            {canEdit && <th aria-label="Actions" style={{ width: '1%' }} />}
          </tr>
        </thead>
        <tbody>
          {data.references.map((ref) => (
            <tr key={`bundle_ref_${ref.id}`}>
              {/* small: same size as the sm selects and buttons in the other columns */}
              <td className="ps-3 small" style={{ wordBreak: 'break-word' }}>
                <Citation literature={new Literature(ref)} />
                {ref.doi && (
                  <div className="text-muted">{`DOI: ${ref.doi}`}</div>
                )}
              </td>
              <td>{renderType(ref)}</td>
              <td className="text-center px-3">{renderCoverage(ref)}</td>
              {canEdit && <td className="pe-3">{renderActions(ref)}</td>}
            </tr>
          ))}
        </tbody>
      </Table>
    );
  };

  return (
    <>
      <OverlayTrigger
        placement="top"
        overlay={
          <Tooltip id="tt_embargo_references">
            References of all submissions in this embargo
          </Tooltip>
        }
      >
        <Button
          size="sm"
          variant="light"
          disabled={disabled}
          onClick={() => setShow(true)}
        >
          <i
            className={compact ? 'fa fa-book' : 'fa fa-book me-1'}
            aria-hidden="true"
          />
          {!compact && 'References'}
        </Button>
      </OverlayTrigger>
      <Modal
        show={show}
        onHide={handleClose}
        size="xl"
        centered
        backdrop="static"
      >
        <Modal.Header closeButton>
          <Modal.Title>
            <i className="fa fa-book me-2" />
            {`References${bundleLabel ? ` of ${bundleLabel}` : ''}`}
          </Modal.Title>
        </Modal.Header>
        <Modal.Body
          className="bg-light"
          style={{ maxHeight: '80vh', overflowY: 'auto' }}
        >
          <p className="small text-muted">
            The references cited by the submissions of this embargo. Adding or
            applying one cites it on every submission; removing takes it off
            every submission. A reference only some submissions cite stays where
            it is until you apply or remove it. Submissions whose DOI metadata
            is already being registered are left untouched.
          </p>
          {renderResult()}
          {renderAddForm()}
          <Card className="shadow-sm border-0">
            <Card.Header className="bg-info text-white py-2 fw-bold d-flex align-items-center gap-2">
              References in this embargo
              {data && (
                <Badge bg="light" className="text-primary rounded-pill">
                  {data.references.length}
                </Badge>
              )}
            </Card.Header>
            <Card.Body className="p-0">{renderList()}</Card.Body>
          </Card>
        </Modal.Body>
        <Modal.Footer className="bg-light py-1 justify-content-start">
          <Button variant="secondary" disabled={busy} onClick={handleClose}>
            Close
          </Button>
        </Modal.Footer>
      </Modal>
    </>
  );
}

EmbargoReferencesModal.propTypes = {
  collectionId: PropTypes.number,
  bundleLabel: PropTypes.string,
  disabled: PropTypes.bool,
  compact: PropTypes.bool,
  // Reviewers and the bundle's submitters may change the references; everybody else who can open
  // the bundle only gets to read them.
  canEdit: PropTypes.bool,
  // Called after every change, to refresh what the page shows of the submissions.
  onChanged: PropTypes.func,
};

EmbargoReferencesModal.defaultProps = {
  collectionId: null,
  bundleLabel: '',
  disabled: false,
  compact: false,
  canEdit: false,
  onChanged: null,
};

export default EmbargoReferencesModal;
