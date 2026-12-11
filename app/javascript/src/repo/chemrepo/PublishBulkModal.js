import React, { useState, useEffect, useMemo, useCallback } from 'react';
import PropTypes from 'prop-types';
import {
  Alert,
  Badge,
  Button,
  Form,
  Modal,
  OverlayTrigger,
  Spinner,
  Table,
  Tooltip,
} from 'react-bootstrap';
import Select from 'react-select';
import Immutable from 'immutable';
import Reaction from 'src/models/Reaction';
import Sample from 'src/models/Sample';
import Literature from 'src/models/Literature';
import UIStore from 'src/stores/alt/stores/UIStore';
import UserStore from 'src/stores/alt/stores/UserStore';
import ElementActions from 'src/stores/alt/actions/ElementActions';
import UIActions from 'src/stores/alt/actions/UIActions';
import NotificationActions from 'src/stores/alt/actions/NotificationActions';
import SamplesFetcher from 'src/fetchers/SamplesFetcher';
import RepositoryFetcher from 'src/repo/fetchers/RepositoryFetcher';
import CollaboratorFetcher from 'src/repo/fetchers/CollaboratorFetcher';
import EmbargoFetcher from 'src/repo/fetchers/EmbargoFetcher';
import RepoLoadingActions from 'src/repo/actions/RepoLoadingActions';
import { EmbargoCom } from 'src/repo/repoHome/RepoCommon';
import defaultAnalysisPublish from 'src/repo/others/defaultAnalysisPublish';
import UserAffInfo from 'src/repo/chemrepo/publish-helper';
import {
  bulkAnalysesIds,
  bulkChecksByKey,
  defaultRefIds,
  elementKey,
  preselectReactionAnalyses,
} from 'src/repo/chemrepo/publish-selection';

// Each selected element is loaded in full to be checked, so the selection is capped.
export const MAX_BULK_ELEMENTS = 50;

// ReactionsFetcher.fetchById also primes the gas-phase and weight-percentage
// stores of the reaction being edited, which a list of reactions must not touch.
const fetchReaction = (id) =>
  fetch(`/api/v1/reactions/${id}.json`, { credentials: 'same-origin' })
    .then((response) => response.json())
    .then((json) => {
      if (!json.reaction) return null;
      const reaction = new Reaction(json.reaction);
      reaction.literatures = (json.literatures || [])
        .map((l) => new Literature(l))
        .reduce((acc, l) => acc.set(l.literal_id, l), new Immutable.Map());
      const prepared = new Reaction(defaultAnalysisPublish(reaction));
      preselectReactionAnalyses(prepared);
      return prepared;
    });

const loadElements = (reactionIds, sampleIds) =>
  Promise.all([
    ...reactionIds.map((id) => fetchReaction(id)),
    ...sampleIds.map((id) => SamplesFetcher.fetchById(id)),
  ]).then((loaded) => loaded.filter((el) => el && typeof el.id === 'number'));

const ElementRow = React.memo(function ElementRow({
  element,
  checks,
  analysesCount,
  refsCount,
  included,
  onToggle,
}) {
  const failures = checks.filter((c) => !c.value);
  const ready = failures.length === 0;
  const icon = element.type === 'sample' ? 'icon-sample' : 'icon-reaction';

  return (
    <tr className={ready ? '' : 'text-muted'}>
      <td className="align-middle">
        <Form.Check
          type="checkbox"
          id={`bulk-${element.type}-${element.id}`}
          aria-label={`Submit ${element.short_label}`}
          disabled={!ready}
          checked={ready && included}
          onChange={() => onToggle(element)}
        />
      </td>
      <td className="align-middle text-nowrap">
        <i className={`${icon} me-1`} />
        {element.short_label}
      </td>
      <td className="align-middle">
        {element.name || element.molecule_iupac_name || ''}
      </td>
      <td className="align-middle text-center">{analysesCount}</td>
      <td className="align-middle text-center">{refsCount}</td>
      <td className="align-middle">
        {ready ? (
          <Badge bg="success">Ready</Badge>
        ) : (
          <OverlayTrigger
            placement="left"
            overlay={
              <Tooltip id={`bulk-tip-${element.type}-${element.id}`}>
                {failures.map((f) => (
                  <div key={f.label + f.message}>{f.message}</div>
                ))}
              </Tooltip>
            }
          >
            <span className="text-danger small">
              <i className="fa fa-times-circle me-1" />
              {failures[0].message}
              {failures.length > 1 && ` (+${failures.length - 1})`}
            </span>
          </OverlayTrigger>
        )}
      </td>
    </tr>
  );
});

ElementRow.propTypes = {
  element: PropTypes.oneOfType([
    PropTypes.instanceOf(Sample),
    PropTypes.instanceOf(Reaction),
  ]).isRequired,
  checks: PropTypes.arrayOf(
    PropTypes.shape({
      label: PropTypes.string,
      value: PropTypes.bool,
      message: PropTypes.string,
    }),
  ).isRequired,
  analysesCount: PropTypes.number.isRequired,
  refsCount: PropTypes.number.isRequired,
  included: PropTypes.bool.isRequired,
  onToggle: PropTypes.func.isRequired,
};

export default function PublishBulkModal({ show, onHide }) {
  const [currentUser] = useState(() => UserStore.getState().currentUser);
  const [loading, setLoading] = useState(true);
  // the number of selected elements, when more than can be submitted at once
  const [truncated, setTruncated] = useState(0);
  const [loadError, setLoadError] = useState(null);
  const [elements, setElements] = useState([]);
  // sample id => labels of the reactions it is a product of
  const [productsOf, setProductsOf] = useState({});
  const [excluded, setExcluded] = useState(new Set());
  const [bundles, setBundles] = useState([]);
  const [collaborations, setCollaborations] = useState([]);
  const [selectedUsers, setSelectedUsers] = useState([]);
  const [selectedReviewers, setSelectedReviewers] = useState([]);
  const [selectedEmbargo, setSelectedEmbargo] = useState('-1');
  const [noEmbargo, setNoEmbargo] = useState(false);
  const [selectedLicense, setSelectedLicense] = useState('CC BY');
  const [cc0Consent, setCc0Consent] = useState({
    consent1: false,
    consent2: false,
  });
  const [addMeAsAuthor, setAddMeAsAuthor] = useState(true);
  const [addGroupLeadAsAuthor, setAddGroupLeadAsAuthor] = useState(true);
  const [behalfAsAuthor, setBehalfAsAuthor] = useState(false);
  const [noSolvent, setNoSolvent] = useState(false);
  const [noAmountYield, setNoAmountYield] = useState(false);

  useEffect(() => {
    if (!show) return undefined;
    let active = true;
    setLoading(true);
    setLoadError(null);
    EmbargoFetcher.fetchEmbargoCollections(true).then((result) => {
      if (active) setBundles(result.repository || []);
    });
    CollaboratorFetcher.fetchMyCollaborations().then((result) => {
      if (!active) return;
      const collabs = result?.authors || [];
      setCollaborations(collabs);
      setSelectedReviewers(
        collabs
          .filter((c) => c.is_group_lead)
          .map((c) => ({ label: c.name, value: c.id })),
      );
    });
    RepositoryFetcher.fetchBulkSelection(UIStore.getState())
      .then((selection) => {
        if (!active) return [];
        if (selection.error) throw new Error(selection.error);
        setProductsOf(selection.products || {});
        const reactionIds = selection.reactions || [];
        const sampleIds = selection.samples || [];
        const selected = reactionIds.length + sampleIds.length;
        setTruncated(selected > MAX_BULK_ELEMENTS ? selected : 0);
        const reactions = reactionIds.slice(0, MAX_BULK_ELEMENTS);
        return loadElements(
          reactions,
          sampleIds.slice(0, MAX_BULK_ELEMENTS - reactions.length),
        );
      })
      .then((loaded) => {
        if (!active) return;
        setElements(loaded);
        setLoading(false);
      })
      .catch((error) => {
        console.log(error);
        if (!active) return;
        setLoadError(
          'The selected elements could not be loaded. Close and try again.',
        );
        setLoading(false);
      });
    return () => {
      active = false;
    };
  }, [show]);

  const checksByKey = useMemo(
    () =>
      bulkChecksByKey(elements, {
        excluded,
        productsOf,
        noSolvent,
        noAmountYield,
      }),
    [elements, excluded, productsOf, noSolvent, noAmountYield],
  );

  // what each element submits: computed once, not on every render of its row
  const submissionByKey = useMemo(() => {
    const result = {};
    elements.forEach((element) => {
      result[elementKey(element)] = {
        analysesIds: bulkAnalysesIds(element),
        refIds: defaultRefIds(element),
      };
    });
    return result;
  }, [elements]);

  const toSubmit = elements.filter(
    (el) =>
      !excluded.has(elementKey(el)) &&
      checksByKey[elementKey(el)].every((c) => c.value),
  );

  const authorCount =
    selectedUsers.length +
    (addMeAsAuthor ? 1 : 0) +
    (addGroupLeadAsAuthor
      ? collaborations.filter((c) => c.is_group_lead).length
      : 0);

  const problems = [
    toSubmit.length === 0 && 'Nothing to submit',
    selectedEmbargo === '-1' &&
      !noEmbargo &&
      'Select an embargo bundle, or confirm publishing right after review',
    authorCount < 1 && 'At least one author is required',
    selectedUsers.length > 0 &&
      !behalfAsAuthor &&
      'Confirm you are contributing on behalf of the authors',
    selectedLicense === 'CC0' &&
      (!cc0Consent.consent1 || !cc0Consent.consent2) &&
      'Confirm the CC0 licence terms',
  ].filter(Boolean);

  const toggleElement = useCallback((element) => {
    setExcluded((prev) => {
      const next = new Set(prev);
      const key = elementKey(element);
      if (next.has(key)) next.delete(key);
      else next.add(key);
      return next;
    });
  }, []);

  const handleSubmit = () => {
    if (problems.length > 0) return;
    RepoLoadingActions.start();
    RepositoryFetcher.publishBulk({
      elements: toSubmit.map((el) => ({
        type: el.type === 'sample' ? 'Sample' : 'Reaction',
        id: el.id,
        analysesIds: submissionByKey[elementKey(el)].analysesIds,
        refs: submissionByKey[elementKey(el)].refIds,
      })),
      coauthors: selectedUsers.map((u) => u.value),
      reviewers: selectedReviewers.map((u) => u.value),
      embargo: selectedEmbargo,
      license: selectedLicense,
      addMe: addMeAsAuthor,
      addGroupLead: addGroupLeadAsAuthor,
    }).then((submitted) => {
      RepoLoadingActions.stop();
      if (!submitted) return;
      NotificationActions.add({
        title: 'Submitted',
        message: `${submitted.length} element(s) are being processed. You will be notified for each one.`,
        level: 'success',
        dismissible: 'button',
        autoDismiss: 6,
        position: 'tr',
        uid: 'publish_bulk_done',
      });
      UIActions.uncheckWholeSelection();
      ElementActions.refreshElements('sample');
      ElementActions.refreshElements('reaction');
      onHide();
    });
  };

  const userOptions = collaborations.map((c) => ({
    label: c.name,
    value: c.id,
  }));
  const embargoOpts = bundles.map((col) => {
    const tag = col.taggable_data || {};
    return { value: col.element_id, name: tag.label, label: tag.label };
  });

  const renderElements = () => {
    if (loading) {
      return (
        <div className="text-center my-4">
          <Spinner animation="border" size="sm" className="me-2" />
          Checking the selected elements...
        </div>
      );
    }
    if (loadError) return <Alert variant="danger">{loadError}</Alert>;
    if (elements.length === 0) {
      return (
        <Alert variant="warning">
          Select samples or reactions in the list first.
        </Alert>
      );
    }
    return (
      <Table size="sm" hover className="mb-2">
        <thead>
          <tr>
            <th aria-label="Include" />
            <th>Label</th>
            <th>Name</th>
            <th className="text-center">Analyses</th>
            <th className="text-center">References</th>
            <th>Status</th>
          </tr>
        </thead>
        <tbody>
          {elements.map((el) => (
            <ElementRow
              key={elementKey(el)}
              element={el}
              checks={checksByKey[elementKey(el)]}
              analysesCount={submissionByKey[elementKey(el)].analysesIds.length}
              refsCount={submissionByKey[elementKey(el)].refIds.length}
              included={!excluded.has(elementKey(el))}
              onToggle={toggleElement}
            />
          ))}
        </tbody>
      </Table>
    );
  };

  return (
    <Modal show={show} size="xl" onHide={onHide} animation>
      <Modal.Header closeButton>
        <Modal.Title>Submit Selection for Publication</Modal.Title>
      </Modal.Header>
      <Modal.Body
        style={{ maxHeight: 'calc(100vh - 210px)', overflowY: 'auto' }}
      >
        <EmbargoCom
          opts={embargoOpts}
          selectedValue={selectedEmbargo}
          onEmbargoChange={(val) => val && setSelectedEmbargo(val)}
          selectedLicense={selectedLicense}
          disableLicense={false}
          onLicenseChange={(val) => {
            if (!val) return;
            setSelectedLicense(val);
            setCc0Consent({ consent1: false, consent2: false });
          }}
          onCC0ConsentChange={(val, type) =>
            setCc0Consent((prev) => ({ ...prev, [type]: val }))
          }
          cc0Deed={cc0Consent}
        />
        {selectedEmbargo === '-1' && (
          <Form.Check
            type="checkbox"
            id="bulk-no-embargo"
            className="mb-2"
            checked={noEmbargo}
            onChange={() => setNoEmbargo((p) => !p)}
            label="I know that the data submitted without an embargo bundle will be published immediately
              after a successful review."
          />
        )}
        {selectedEmbargo === '0' && (
          <div className="small text-muted mb-2">
            All submitted elements go into the same new embargo bundle.
          </div>
        )}

        <h6 className="mt-3">Elements</h6>
        {truncated > 0 && (
          <Alert variant="info" className="py-2">
            {`${MAX_BULK_ELEMENTS} of the ${truncated} selected elements are shown: no more can be submitted at once.`}
          </Alert>
        )}
        {renderElements()}
        <div className="mb-3">
          <Form.Check
            type="checkbox"
            id="bulk-no-solvent"
            checked={noSolvent}
            onChange={() => setNoSolvent((p) => !p)}
            label="None of the selected reactions has solvents"
          />
          <Form.Check
            type="checkbox"
            id="bulk-no-amount-yield"
            checked={noAmountYield}
            onChange={() => setNoAmountYield((p) => !p)}
            label="Skip amount and yield validation for every selected reaction (no product amounts or yields)"
          />
        </div>
        <div className="small text-muted mb-3">
          Every valid analysis and every categorised reference of an element is
          submitted. To choose them, to submit a reaction scheme only or a new
          version, use the publish panel of the element.
        </div>

        <h6>Authors</h6>
        <div className="d-flex flex-column gap-1 mb-2">
          <Form.Check
            type="checkbox"
            id="bulk-add-me"
            checked={addMeAsAuthor}
            onChange={() => setAddMeAsAuthor((p) => !p)}
            label={`Add me (${currentUser?.name || ''}) as author`}
          />
          <Form.Check
            type="checkbox"
            id="bulk-add-leads"
            checked={addGroupLeadAsAuthor}
            onChange={() => setAddGroupLeadAsAuthor((p) => !p)}
            label="Add group leads as authors"
          />
          <Form.Check
            type="checkbox"
            id="bulk-behalf"
            checked={behalfAsAuthor}
            onChange={() => setBehalfAsAuthor((p) => !p)}
            label={`I am contributing on behalf of the author${authorCount > 1 ? 's' : ''}`}
          />
        </div>
        <Select
          isMulti
          isSearchable
          placeholder="Search and select authors..."
          value={selectedUsers}
          options={userOptions}
          onChange={(val) => setSelectedUsers(val || [])}
        />
        <div className="mt-1">
          {UserAffInfo({
            users: selectedUsers,
            collaborations,
            parentId: 'bulk-author',
          })}
        </div>

        <h6 className="mt-3">Group Lead / Additional Reviewers</h6>
        <Select
          isMulti
          isSearchable
          placeholder="Search and select reviewers..."
          value={selectedReviewers}
          options={userOptions}
          onChange={(val) => setSelectedReviewers(val || [])}
        />
        <div className="mt-1">
          {UserAffInfo({
            users: selectedReviewers,
            collaborations,
            parentId: 'bulk-reviewer',
          })}
        </div>
      </Modal.Body>
      <Modal.Footer className="d-flex justify-content-between">
        <div className="small text-danger">
          {!loading && problems.join(' · ')}
        </div>
        <div className="d-flex gap-2">
          <Button variant="light" onClick={onHide}>
            Close
          </Button>
          <Button
            variant="primary"
            disabled={loading || problems.length > 0}
            onClick={handleSubmit}
          >
            <i className="fa fa-paper-plane me-1" />
            {`Submit ${toSubmit.length} element${toSubmit.length === 1 ? '' : 's'}`}
          </Button>
        </div>
      </Modal.Footer>
    </Modal>
  );
}

PublishBulkModal.propTypes = {
  show: PropTypes.bool.isRequired,
  onHide: PropTypes.func.isRequired,
};
