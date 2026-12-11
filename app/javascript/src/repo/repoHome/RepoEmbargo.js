import React, { Component } from 'react';
import {
  Card,
  Col,
  Row,
  ButtonToolbar,
  Button,
  OverlayTrigger,
  Tooltip,
} from 'react-bootstrap';
import Select from 'react-select';
import RepoEmbargoDetails from 'src/repo/repoHome/RepoEmbargoDetails';
import RepoEmbargoEntry from 'src/repo/repoHome/RepoEmbargoEntry';
import EmbargoActions from 'src/repo/actions/EmbargoActions';
import EmbargoStore from 'src/repo/stores/EmbargoStore';
import ConfirmModal from 'src/components/common/ConfirmModal';
import { InfoMetadataModal } from 'src/repo/repoHome/RepoEmbargoModal';
import RepoFundingModal from 'src/repo/chemrepo/common/RepoFundingModal';
import RepoReviewAuthorsModal from 'src/repo/chemrepo/common/RepoReviewAuthorsModal';
import EmbargoReferencesModal from 'src/repo/chemrepo/common/EmbargoReferencesModal';
import EmbargoCommentsModal from 'src/repo/chemrepo/common/EmbargoCommentsModal';
import EmbargoBundleModal from 'src/repo/chemrepo/common/EmbargoBundleModal';
import EmbargoReleaseModal from 'src/repo/chemrepo/common/EmbargoReleaseModal';
import EmbargoFetcher from 'src/repo/fetchers/EmbargoFetcher';
import RepoEmbargoOverview from 'src/repo/repoHome/RepoEmbargoOverview';
import RepositoryFetcher from 'src/repo/fetchers/RepositoryFetcher';
import SplitPaneResizer, { DEFAULT_LIST_WIDTH } from 'src/repo/chemrepo/common/SplitPaneResizer';
import RepoPaginationFooter from 'src/repo/chemrepo/common/RepoPaginationFooter';
import RepoConst from 'src/repo/chemrepo/common/RepoConst';

const tipBtn = (message, button) => (
  <OverlayTrigger placement="top" overlay={<Tooltip>{message}</Tooltip>}>
    {button}
  </OverlayTrigger>
);

const bundleLabel = (col) => col?.taggable_data?.label || `Embargo_${col?.element_id}`;

// Left inside the toolbar, an open menu sits underneath the entry list's zoom
// buttons and the detail pane's button bar; rendered into <body> it stays on
// top. 1050 keeps it below Bootstrap modals.
const toolbarSelectProps = {
  classNamePrefix: 'repo-select',
  menuPortalTarget: typeof document !== 'undefined' ? document.body : null,
  styles: { menuPortal: (base) => ({ ...base, zIndex: 1050 }) },
};

export default class RepoEmbargo extends Component {
  constructor(props) {
    super(props);
    this.state = {
      elements: [],
      current_user: {},
      currentElement: null,
      moveElement: {},
      selectEmbargo: null,
      bundles: [],
      showConfirmModal: false,
      showMoveModal: false,
      showInfoModal: false,
      showCommentsModal: false,
      showReleaseModal: false,
      filterContributor: null,
      filterState: 'All',
      stateCounts: {},
      totalElements: 0,
      page: 1,
      perPage: 10,
      pages: 1,
      listWidth: DEFAULT_LIST_WIDTH,
    };
    this.resizer = new SplitPaneResizer(this);
    this.onChange = this.onChange.bind(this);
    this.handleContributorFilter = this.handleContributorFilter.bind(this);
    this.handleStateFilter = this.handleStateFilter.bind(this);
    this.handleElementSelection = this.handleElementSelection.bind(this);
    this.handlePageChange = this.handlePageChange.bind(this);
    this.handlePerPageChange = this.handlePerPageChange.bind(this);
    this.handleEmbargoAccount = this.handleEmbargoAccount.bind(this);
    this.handleEmbargoRelease = this.handleEmbargoRelease.bind(this);
    this.handleReleaseConfirm = this.handleReleaseConfirm.bind(this);
    this.handleCancelRelease = this.handleCancelRelease.bind(this);
    this.handleEmbargoDelete = this.handleEmbargoDelete.bind(this);
    this.handleMoveEmbargo = this.handleMoveEmbargo.bind(this);
    this.handleMoveShow = this.handleMoveShow.bind(this);
    this.handleMoveClose = this.handleMoveClose.bind(this);
    this.handleInfoShow = this.handleInfoShow.bind(this);
    this.handleInfoClose = this.handleInfoClose.bind(this);
    this.handleCommentsShow = this.handleCommentsShow.bind(this);
    this.handleCommentsClose = this.handleCommentsClose.bind(this);
    this.handleCommentsSave = this.handleCommentsSave.bind(this);
    this.handleOverview = this.handleOverview.bind(this);
    this.handleAuthorsApplied = this.handleAuthorsApplied.bind(this);
    this.handleReferencesChanged = this.handleReferencesChanged.bind(this);
  }

  componentDidMount() {
    EmbargoStore.listen(this.onChange);
    EmbargoActions.fetchEmbargoBundle();
    this.updateLayoutClasses();
  }

  componentDidUpdate(prevProps, prevState) {
    const wasOverview = prevState.selectEmbargo === null && prevState.bundles?.length > 0;
    const isOverview = this.state.selectEmbargo === null && this.state.bundles?.length > 0;
    if (wasOverview !== isOverview) this.updateLayoutClasses();
  }

  componentWillUnmount() {
    EmbargoStore.unlisten(this.onChange);
    this.resizer.stop();
    const el = document.querySelector('.home-content-with-fixed-header');
    if (el) el.classList.remove('embargo-overview-mode', 'has-split-view');
  }

  onChange(state) {
    let {
      selectEmbargo, elements, current_user, currentElement, bundles, page, perPage, pages,
      filterState, stateCounts, totalElements,
    } = this.state;
    if (state.selectEmbargo) ({ selectEmbargo } = state);
    if (state.elements) ({ elements } = state);
    if (state.current_user) ({ current_user } = state);
    currentElement = state.currentElement || (this.state.currentElement ? null : currentElement);
    if (state.bundles) ({ bundles } = state);
    if (state.page) ({ page } = state);
    if (state.perPage) ({ perPage } = state);
    if (state.pages) ({ pages } = state);
    if (state.filterState) ({ filterState } = state);
    if (state.stateCounts) ({ stateCounts } = state);
    if (state.totalElements !== undefined) ({ totalElements } = state);

    const changed =
      selectEmbargo?.id !== this.state.selectEmbargo?.id
      || JSON.stringify(elements) !== JSON.stringify(this.state.elements)
      || current_user?.id !== this.state.current_user?.id
      || currentElement !== this.state.currentElement
      || bundles !== this.state.bundles
      || page !== this.state.page
      || perPage !== this.state.perPage
      || pages !== this.state.pages
      || filterState !== this.state.filterState
      || totalElements !== this.state.totalElements
      || JSON.stringify(stateCounts) !== JSON.stringify(this.state.stateCounts);
    if (!changed) return;

    const match = bundles?.find(b => b.element_id === selectEmbargo?.element_id);
    if (!match) {
      this.setState({
        selectEmbargo: null, elements, current_user, currentElement, bundles, page, perPage, pages,
        filterState: 'All', stateCounts: {}, totalElements: 0,
      });
      return;
    }
    const merged = {
      selectEmbargo, elements, current_user, currentElement, bundles, page, perPage, pages,
      filterState, stateCounts, totalElements,
    };

    // Opening a submission, closing it or paging through the list only changes
    // what is on screen — the bundle itself is untouched. Reloading it there
    // costs a /embargo/refresh POST (it rewrites taggable_data and the DataCite
    // XML) plus a second list fetch that snaps the list back to page 1.
    if (selectEmbargo?.element_id === this.state.selectEmbargo?.element_id) {
      this.setState(merged);
      return;
    }

    // A different bundle arrived from the store. Its first page came along when it was listed;
    // fetching it again here let a late answer for one bundle and the answer for the next
    // reopen each other without end. Only a deep link to one of its submissions, which
    // brings the bundle without its list, loads the first page.
    const listed = String(state.selectEmbargoId) === String(selectEmbargo.element_id);
    this.setState(
      merged,
      () => {
        if (!listed) EmbargoActions.getEmbargoElements(selectEmbargo.element_id, 1, this.state.perPage, 'All');
        this.refreshBundle(selectEmbargo);
      }
    );
  }

  // The bundle metadata (authors, DOIs, DataCite XML) is recomputed server-side.
  // Do it once when a bundle is opened, not on every interaction with its list.
  refreshBundle(embargo) {
    if (!embargo?.element_id) return;
    EmbargoFetcher.refreshEmbargo(embargo)
      .then((result) => {
        if (!result || result.error) return;
        this.setState(prev => (
          prev.selectEmbargo?.element_id === result.element_id ? { selectEmbargo: result } : null
        ));
      })
      .catch(err => console.log(err)); // eslint-disable-line no-console
  }

  // Both embargo modes are fixed-height layouts that scroll internally, so the
  // outer content area must stop scrolling in either of them — otherwise the
  // list column grows past the viewport and takes the pinned toolbar and
  // pagination strip with it. Same handshake RepoPubl/RepoReview use.
  updateLayoutClasses() {
    const isOverview = this.state.selectEmbargo === null && this.state.bundles?.length > 0;
    const el = document.querySelector('.home-content-with-fixed-header');
    if (!el) return;
    el.classList.toggle('embargo-overview-mode', isOverview);
    el.classList.toggle('has-split-view', !isOverview);
  }

  onClickDelete() { this.setState({ showConfirmModal: true }); }

  handleMoveShow(element) { this.setState({ showMoveModal: true, moveElement: element }); }
  handleMoveClose() { this.setState({ showMoveModal: false, moveElement: {} }); }
  handleInfoShow() { this.setState({ showInfoModal: true }); }
  handleInfoClose() { this.setState({ showInfoModal: false }); }
  handleCommentsShow() { this.setState({ showCommentsModal: true }); }
  handleCommentsClose() { this.setState({ showCommentsModal: false }); }

  handleOverview() {
    this.setState({
      selectEmbargo: null,
      elements: [],
      selectEmbargoId: null,
      filterContributor: null,
      filterState: 'All',
      stateCounts: {},
      totalElements: 0,
    });
  }

  handleContributorFilter(selected) {
    this.setState({ filterContributor: selected ? selected.value : null });
  }

  // The state filter is applied server-side so the paginated list and the page
  // count stay in sync with it; the bundle-wide state counts come back with
  // every page, independent of the filter.
  handleStateFilter(selected) {
    const { selectEmbargo, perPage } = this.state;
    if (!selectEmbargo) return;
    const filterState = selected?.value || 'All';
    this.setState({ filterState }, () => {
      EmbargoActions.getEmbargoElements(selectEmbargo.element_id, 1, perPage, filterState);
    });
  }

  handleCommentsSave(comment) {
    const { selectEmbargo, bundles } = this.state;
    RepositoryFetcher.repoReviewPublish(selectEmbargo?.element_id, 'collection', comment, 'Comments', {}, null)
      .then((result) => {
        if (result.review && selectEmbargo) {
          selectEmbargo.review = result.review;
          const index = bundles.findIndex(b => b.element_id === selectEmbargo.element_id);
          if (index !== -1) bundles[index] = selectEmbargo;
        }
        this.setState({ showCommentsModal: false, selectEmbargo, bundles });
      })
      .catch(err => console.log(err)); // eslint-disable-line no-console
  }

  handleElementSelection(selected) {
    if (!selected) return;
    const { bundles } = this.state;
    const selectEmbargo = bundles.find(b => b.element_id === selected.value);
    this.setState(
      { selectEmbargo, filterState: 'All' },
      () => {
        EmbargoActions.getEmbargoElements(selected.value, 1, this.state.perPage, 'All');
        this.refreshBundle(selectEmbargo);
      }
    );
  }

  handlePageChange(newPage) {
    const { selectEmbargo, pages, perPage, filterState } = this.state;
    if (!selectEmbargo || newPage < 1 || newPage > (pages || 1)) return;
    EmbargoActions.getEmbargoElements(selectEmbargo.element_id, newPage, perPage, filterState);
  }

  handlePerPageChange(newPerPage) {
    const { selectEmbargo, filterState } = this.state;
    if (!selectEmbargo) return;
    EmbargoActions.getEmbargoElements(selectEmbargo.element_id, 1, newPerPage, filterState);
  }

  isSubmitter() {
    const { selectEmbargo, current_user } = this.state;
    return current_user?.id === selectEmbargo?.published_by
      || (selectEmbargo?.review?.submitters || []).includes(current_user?.id);
  }

  // Reviewers and the bundle's submitters may change it; embargo viewers and the anonymous
  // accounts generated for a bundle only get to read it.
  canAct() {
    const { selectEmbargo, current_user } = this.state;
    return !!selectEmbargo && !!current_user && (current_user.is_reviewer || this.isSubmitter());
  }

  // The bundle's own metadata is rebuilt from its submissions, so both the list and the header
  // have to come back from the server after a bulk edit.
  handleAuthorsApplied() {
    const { selectEmbargo, page, perPage, filterState } = this.state;
    EmbargoActions.getEmbargoElements(selectEmbargo.element_id, page, perPage, filterState);
    EmbargoActions.fetchEmbargoBundle();
  }

  // The list does not show references, but an open submission does: reload it.
  handleReferencesChanged() {
    const { currentElement } = this.state;
    if (!currentElement) return;
    const type = currentElement.sample ? 'sample' : 'reaction';
    EmbargoActions.displayReviewEmbargo(type, currentElement[type]?.id);
  }

  handleEmbargoAccount() {
    const { selectEmbargo, current_user } = this.state;
    if (!selectEmbargo) { alert('Please select an embargo first!'); return; }
    if (current_user.id !== selectEmbargo.published_by) {
      alert('only the submitter can generate a temporary account!');
      return;
    }
    EmbargoActions.generateEmbargoAccount(selectEmbargo.element_id);
    alert(`A temporary account for [${bundleLabel(selectEmbargo)}] has been created. The details have been sent to you by e-mail.`);
  }

  handleEmbargoRelease() {
    const { selectEmbargo } = this.state;
    if (!selectEmbargo) { alert('Please select an embargo first!'); return; }
    if (!this.isSubmitter()) { alert('only the submitter can perform the release!'); return; }
    this.setState({ showReleaseModal: true });
  }

  handleReleaseConfirm() {
    const { selectEmbargo } = this.state;
    this.setState({ showReleaseModal: false });
    EmbargoActions.releaseEmbargo(selectEmbargo.element_id);
  }

  handleCancelRelease() {
    const { selectEmbargo } = this.state;
    if (!selectEmbargo) return;
    EmbargoActions.cancelEmbargoRelease(selectEmbargo.element_id);
  }

  handleEmbargoDelete(shouldPerform) {
    if (shouldPerform) {
      const { selectEmbargo } = this.state;
      if (!selectEmbargo) alert('Please select an embargo first!');
      else if (!this.isSubmitter()) alert('only the submitter can delete the release!');
      else EmbargoActions.deleteEmbargo(selectEmbargo.element_id);
    }
    this.setState({ showConfirmModal: false });
  }

  handleMoveEmbargo(target) {
    const { selectEmbargo, moveElement } = this.state;
    EmbargoActions.moveEmbargo(selectEmbargo.element_id, target, moveElement);
    this.setState({ showMoveModal: false, moveElement: {} });
  }

  // Anonymous/Release/Delete sit in the pinned toolbar on top, next to the
  // other bundle actions, instead of in a separate bar under the list.
  // The element list only ever holds the current page (and, with the state
  // filter on, only part of the bundle), so "the bundle is empty" and "every
  // entry is accepted" have to be read off the bundle-wide state counts.
  bundleTotal() {
    return Object.values(this.state.stateCounts || {}).reduce((sum, n) => sum + n, 0);
  }

  // A requested release waits for the nightly EmbargoReleaseJob. The bundle list
  // is refetched after the request, so it is fresher than the opened bundle. A
  // bundle that is no longer pending has been released, whatever it still carries.
  releaseRequest() {
    const { selectEmbargo, bundles } = this.state;
    const listed = (bundles || []).find(b => b.element_id === selectEmbargo?.element_id);
    const shown = listed || selectEmbargo;
    if (shown?.state && shown.state !== 'pending') return null;
    return shown?.taggable_data?.release_request || null;
  }

  // Release is the step the whole bundle works towards, so once every entry is
  // accepted it switches to the solid green variant to stand out.
  renderReleaseButton() {
    const { selectEmbargo, stateCounts } = this.state;
    const total = this.bundleTotal();
    const acceptedCnt = stateCounts?.accepted || 0;
    const allAccepted = acceptedCnt > 0 && acceptedCnt === total;
    if (!this.canAct()) return null;

    const request = this.releaseRequest();
    if (request) {
      const at = request.scheduled_for ? new Date(request.scheduled_for).toLocaleString() : 'tonight';
      // A disabled button fires no mouse events, so the span carries the tooltip.
      return (
        <>
          {tipBtn(`Scheduled for the nightly release (${at})`, (
            <span className="d-inline-block">
              <Button size="sm" variant="create" disabled style={{ pointerEvents: 'none' }}>
                <i className="fa fa-clock-o me-1" aria-hidden="true" />
                Release scheduled
              </Button>
            </span>
          ))}
          {tipBtn('Take the scheduled release back; the bundle stays as it is', (
            <Button size="sm" variant="light" onClick={this.handleCancelRelease}>
              <i className="fa fa-times me-1" aria-hidden="true" />
              Cancel release
            </Button>
          ))}
        </>
      );
    }

    return tipBtn('Release', (
      <Button
        size="sm"
        variant={allAccepted ? 'create' : 'light'}
        disabled={!selectEmbargo || !allAccepted}
        onClick={this.handleEmbargoRelease}
      >
        <i className="fa fa-telegram me-1" aria-hidden="true" />
        Release
      </Button>
    ));
  }

  renderActionButtons() {
    const { selectEmbargo } = this.state;
    const total = this.bundleTotal();
    if (!this.canAct()) return null;

    return (
      <>
        {tipBtn('Generate a temporary anonymous account', (
          <Button
            size="sm"
            variant="light"
            disabled={!selectEmbargo || total === 0}
            onClick={this.handleEmbargoAccount}
          >
            <i className="fa fa-envelope-o me-1" aria-hidden="true" />
            Anonymous
          </Button>
        ))}
        {tipBtn('Delete this empty embargo bundle', (
          <Button
            size="sm"
            variant="light"
            disabled={!selectEmbargo || total !== 0}
            onClick={() => this.onClickDelete()}
          >
            <i className="fa fa-trash-o me-1" aria-hidden="true" />
            Delete
          </Button>
        ))}
      </>
    );
  }

  renderBundleOptions(bundles) {
    const { current_user } = this.state;
    return (bundles || [])
      .filter(col => (
        current_user.is_reviewer
        || current_user.is_submitter
        || col.published_by === current_user.id
        || (col.review?.submitters || []).includes(current_user.id)
        || current_user.type === RepoConst.U_TYPE.ANONYMOUS
      ))
      .map(col => ({ value: col.element_id, name: bundleLabel(col), label: bundleLabel(col) }));
  }

  renderContributorOptions(bundles) {
    const contributors = new Set();
    (bundles || []).forEach((col) => {
      const name = col.taggable_data?.contributors?.name;
      if (name) contributors.add(name);
    });
    return Array.from(contributors).sort().map(name => ({ value: name, label: name }));
  }

  // Only the states the bundle actually contains are offered, each with the
  // number of entries behind it.
  renderStateOptions() {
    const counts = this.state.stateCounts || {};
    const order = ['pending', 'reviewed', 'accepted'];
    const rank = s => (order.indexOf(s) === -1 ? order.length : order.indexOf(s));
    const states = Object.keys(counts)
      .sort((a, b) => rank(a) - rank(b) || a.localeCompare(b));
    return [
      { value: 'All', label: `All states (${this.bundleTotal()})` },
      ...states.map(s => ({ value: s, label: `${s} (${counts[s]})` })),
    ];
  }

  renderToolbar(bundles) {
    const {
      selectEmbargo, filterContributor, filterState, current_user: currentUser,
    } = this.state;
    const hasComment = selectEmbargo?.review?.history?.length > 0;
    // The review comments are for the reviewers and the submitters, not for the
    // anonymous account a submitter hands out (the API leaves them out for it).
    const showComments = currentUser?.type !== RepoConst.U_TYPE.ANONYMOUS;
    const noElements = this.bundleTotal() === 0;
    const options = this.renderBundleOptions(bundles);
    const stateOptions = this.renderStateOptions();

    // One flex row that wraps: the actions follow the selects directly, and on
    // a narrow window they drop to a line of their own instead of squeezing
    // the selects down to "S..".
    return (
      <div className="repo-embargo-toolbar">
        <div className="repo-embargo-toolbar-filters">
          <Select
            className="repo-embargo-bundle-select"
            {...toolbarSelectProps}
            value={options.find(o => o.value === selectEmbargo?.element_id) || null}
            onChange={this.handleElementSelection}
            options={options}
            clearable={false}
            placeholder="Select an embargo"
            aria-label="Select an embargo"
          />
          {!selectEmbargo?.element_id && (
            <Select
              className="repo-embargo-contributor-select"
              {...toolbarSelectProps}
              value={this.renderContributorOptions(bundles).find(o => o.value === filterContributor) || null}
              onChange={this.handleContributorFilter}
              options={this.renderContributorOptions(bundles)}
              isClearable
              placeholder="Filter by contributor..."
              aria-label="Filter by contributor"
            />
          )}
          {selectEmbargo?.element_id && (
            <Select
              className="repo-embargo-state-select"
              {...toolbarSelectProps}
              value={stateOptions.find(o => o.value === filterState) || stateOptions[0]}
              onChange={this.handleStateFilter}
              options={stateOptions}
              isClearable={false}
              isSearchable={false}
              placeholder="Filter by state..."
              aria-label="Filter by state"
            />
          )}
        </div>
        {selectEmbargo?.element_id && (
          <ButtonToolbar className="repo-embargo-toolbar-actions">
            {tipBtn('Show all embargos', (
              <Button size="sm" variant="light" onClick={this.handleOverview}>
                <i className="fa fa-list-ul me-1" aria-hidden="true" />
                All Embargoes
              </Button>
            ))}
            {this.renderReleaseButton()}
            {showComments && tipBtn('Comments', (
              <Button
                size="sm"
                variant={hasComment ? 'success' : 'light'}
                disabled={noElements}
                onClick={this.handleCommentsShow}
              >
                <i className="fa fa-comments me-1" aria-hidden="true" />
                Comments
              </Button>
            ))}
            {tipBtn('Info., DOIs and metadata', (
              <Button size="sm" variant="light" disabled={noElements} onClick={this.handleInfoShow}>
                <i className="fa fa-address-card-o me-1" aria-hidden="true" />
                Info. and DOIs
              </Button>
            ))}
            <RepoReviewAuthorsModal
              element={selectEmbargo || {}}
              isEmbargo
              disabled={noElements}
              title=""
              taggData={selectEmbargo?.taggable_data || {}}
              bundleTotal={this.bundleTotal()}
              canApplyToBundle={this.canAct()}
              onBundleApplied={this.handleAuthorsApplied}
            />
            <EmbargoReferencesModal
              collectionId={selectEmbargo?.element_id}
              bundleLabel={bundleLabel(selectEmbargo)}
              disabled={noElements}
              canEdit={this.canAct()}
              onChanged={this.handleReferencesChanged}
            />
            <RepoFundingModal
              elementId={selectEmbargo?.element_id}
              elementType={selectEmbargo?.element_type}
            />
            {this.renderActionButtons()}
          </ButtonToolbar>
        )}
      </div>
    );
  }

  renderPaginationFooter() {
    const { page, perPage, pages } = this.state;
    return (
      <RepoPaginationFooter
        idPrefix="repo-embargo"
        className="list-container-bottom"
        page={page}
        totalPages={Math.max(1, pages || 1)}
        perPage={perPage}
        onPageChange={this.handlePageChange}
        onPerPageChange={this.handlePerPageChange}
      />
    );
  }

  render() {
    const {
      elements, bundles, currentElement, current_user, showConfirmModal,
      showInfoModal, showCommentsModal, selectEmbargo, filterContributor,
      showMoveModal, moveElement, showReleaseModal,
    } = this.state;
    const isOwner = this.isSubmitter();

    if (selectEmbargo === null && bundles?.length > 0) {
      const filteredBundles = filterContributor
        ? bundles.filter(b => b.taggable_data?.contributors?.name === filterContributor)
        : bundles;
      return (
        <Col sm={12} md={12} className="px-2">
          <div className="repo-embargo-overview-wrapper">
            <div className="repo-embargo-overview-toolbar border-bottom pb-2">
              {this.renderToolbar(bundles)}
            </div>
            <div className="repo-embargo-overview-list">
              <RepoEmbargoOverview collections={filteredBundles} currentUser={current_user} />
            </div>
          </div>
        </Col>
      );
    }

    const elementId = selectEmbargo?.element_id || 0;
    const metadata = selectEmbargo?.metadata_xml || '';

    // Fixed-height layout: the bundle toolbar stays pinned on top across the
    // full width, so opening a submission never squeezes it onto two lines;
    // the pagination strip stays pinned at the bottom, and only the entry list
    // between them scrolls, on its own scrollbar. Mirrors the review page.
    return (
      <div className="repo-embargo-container-split" style={{ width: '100%', maxWidth: '2000px', margin: '0 auto' }}>
        <Row className="m-0 repo-embargo-header">
          <Col md={12}>
            <Card className="border-0 mb-2">
              <Card.Body className="p-2">
                {this.renderToolbar(bundles)}
              </Card.Body>
            </Card>
          </Col>
        </Row>
        <Row className="m-0 repo-embargo-body">
          <Col
            className="repo-embargo-list-col"
            md={currentElement ? 4 : 12}
            ref={this.resizer.listRef}
            style={this.resizer.listStyle(!!currentElement)}
          >
            <div className="embargo-list">
              <ul className="list-unstyled mb-0 repo-embargo-results">
                {(elements || []).map(r => (
                  <RepoEmbargoEntry
                    key={`${r.type}-${r.id}`}
                    element={r}
                    onClick={EmbargoActions.displayReviewEmbargo}
                    user={current_user}
                    isOwner={isOwner}
                    currentElement={currentElement}
                    onMoveClick={this.handleMoveShow}
                  />
                ))}
              </ul>
            </div>
            {this.renderPaginationFooter()}
            <ConfirmModal
              showModal={showConfirmModal}
              title="Warning"
              content="Are you sure that you want to delete this ?"
              onClick={this.handleEmbargoDelete}
            />
          </Col>
          {currentElement && <div {...this.resizer.handleProps('repo-embargo-resizer')} />}
          <Col
            className={`review-element${currentElement ? ' repo-embargo-detail-col' : ''}`}
            md={currentElement ? 8 : 0}
          >
            <RepoEmbargoDetails currentElement={currentElement} />
            <EmbargoBundleModal
              show={showMoveModal}
              onHide={this.handleMoveClose}
              element={moveElement}
              bundles={bundles}
              sourceEmbargo={selectEmbargo}
              onConfirm={this.handleMoveEmbargo}
            />
            <InfoMetadataModal
              showModal={showInfoModal}
              selectEmbargo={selectEmbargo}
              metadata={metadata}
              onCloseFn={this.handleInfoClose}
              elementId={elementId}
              elementType="Collection"
            />
            <EmbargoReleaseModal
              show={showReleaseModal}
              bundleLabel={bundleLabel(selectEmbargo)}
              license={selectEmbargo?.taggable_data?.license}
              onHide={() => this.setState({ showReleaseModal: false })}
              onConfirm={this.handleReleaseConfirm}
            />
            <EmbargoCommentsModal
              showModal={showCommentsModal}
              selectEmbargo={selectEmbargo}
              onCloseFn={this.handleCommentsClose}
              onSaveFn={this.handleCommentsSave}
            />
          </Col>
        </Row>
      </div>
    );
  }
}
