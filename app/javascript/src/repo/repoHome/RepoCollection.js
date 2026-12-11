import React, { Component } from 'react';
import PropTypes from 'prop-types';
import {
  Badge, Button, ButtonToolbar, Col, Form, OverlayTrigger, Tooltip,
} from 'react-bootstrap';
import RepoCollectionDetails from 'src/repo/repoHome/RepoCollectionDetails';
import PublicStore from 'src/repo/stores/PublicStore';
import RepoLoadingActions from 'src/repo/actions/RepoLoadingActions';
import { MetadataModal, InfoModal } from 'src/repo/repoHome/RepoEmbargoModal';
import EmbargoFetcher from 'src/repo/fetchers/EmbargoFetcher';
import { DownloadZipBtn } from 'src/repo/repoHome/RepoCommon';
import { getFormattedISODate } from 'src/repo/chemrepo/date-utils';
import SVGView from 'src/repo/chemrepo/SVGViewPan';
import SplitPaneResizer, { DEFAULT_LIST_WIDTH } from 'src/repo/chemrepo/common/SplitPaneResizer';

const PER_PAGE_OPTIONS = [10, 20, 50, 100];

const repoIdOf = (el) => `${el.type === 'Reaction' ? 'CRR' : 'CRS'}-${el.pub_id}`;

const tipBtn = (message, button) => (
  <OverlayTrigger placement="bottom" overlay={<Tooltip id={`tt-${message}`}>{message}</Tooltip>}>
    {button}
  </OverlayTrigger>
);

// The two detail responses are shaped differently: a reaction carries its own
// publication at the top level, a molecule carries the published samples it was
// opened from. A molecule can hold several samples of this bundle, so every
// entry that leads to the open molecule is marked.
const isOpenElement = (el, element) => {
  if (!element || !el) return false;
  if (el.type === 'Reaction') return element.publication?.element_id === el.id;
  return (element.published_samples || []).some((s) => s.sample_id === el.id);
};

const collectionIdFromLocation = () => {
  const id = parseInt(window.location.pathname.split('/').pop(), 10);
  return Number.isNaN(id) ? null : id;
};

function CollectionEntry({ el, active, onSelect }) {
  const onKeyDown = (e) => {
    if (e.key !== 'Enter' && e.key !== ' ') return;
    e.preventDefault();
    onSelect(el);
  };

  // A reaction scheme reads across the whole card; a single structure is capped
  // and centred instead, so the type has to reach the stylesheet.
  const classes = [
    'repo-collection-entry',
    el.type === 'Reaction' ? 'repo-collection-entry-reaction' : '',
    active ? 'repo-collection-entry-active' : '',
  ].filter(Boolean).join(' ');

  return (
    <div
      className={classes}
      role="button"
      tabIndex={0}
      aria-pressed={active}
      onClick={() => onSelect(el)}
      onKeyDown={onKeyDown}
    >
      <div className="repo-collection-entry-svg">
        <SVGView svg={el.svg} type={el.type} className="repo-collection-entry-structure" />
      </div>
      <div className="repo-collection-entry-body">
        <div className="repo-collection-entry-head">
          {/* Blue for reactions, green for samples — the same badge the
              publication search results use. */}
          <Badge
            bg={el.type === 'Reaction' ? 'info' : 'success'}
            className="repo-collection-entry-badge"
            title={el.type}
          >
            <i className={`icon-${(el.type || '').toLowerCase()}`} aria-hidden="true" />
            <span className="visually-hidden">{el.type}</span>
          </Badge>
          <OverlayTrigger
            placement="top"
            overlay={<Tooltip id={`tt-id-${el.type}-${el.id}`}>Chemotion-Repository unique ID</Tooltip>}
          >
            <span className="repo-collection-entry-id">{repoIdOf(el)}</span>
          </OverlayTrigger>
          {el.scheme_only && <span className="repo-collection-entry-tag">scheme</span>}
        </div>
        <dl className="repo-collection-entry-meta">
          <div>
            <dt>Author</dt>
            <dd>{el.published_by || '–'}</dd>
          </div>
          <div>
            <dt>Published on</dt>
            <dd>{getFormattedISODate(el.published_at) || '–'}</dd>
          </div>
          <div>
            <dt>Analyses</dt>
            <dd>{el.ana_cnt || 0}</dd>
          </div>
        </dl>
      </div>
    </div>
  );
}

CollectionEntry.propTypes = {
  // eslint-disable-next-line react/forbid-prop-types
  el: PropTypes.object.isRequired,
  active: PropTypes.bool.isRequired,
  onSelect: PropTypes.func.isRequired,
};

export default class RepoCollection extends Component {
  constructor(props) {
    super(props);
    // The store already holds the bundle when this page is reached through
    // PublicActions.displayCollection: that dispatch happens before this
    // component exists, so subscribing in componentDidMount misses it. Seed
    // from the store instead, and fall back to the id in the URL for a direct
    // hit on /home/publications/collections/:id.
    const { selectEmbargo } = PublicStore.getState();
    this.state = {
      elements: [],
      element: null,
      selectEmbargo: selectEmbargo || null,
      currentUser: null,
      page: 1,
      perPage: PER_PAGE_OPTIONS[0],
      pages: 1,
      totalElements: 0,
      loading: false,
      showInfoModal: false,
      showMetadataModal: false,
      listWidth: DEFAULT_LIST_WIDTH,
    };
    this.resizer = new SplitPaneResizer(this);
    this.onChange = this.onChange.bind(this);
    this.handleSelectElement = this.handleSelectElement.bind(this);
    this.handleCloseElement = this.handleCloseElement.bind(this);
    this.handlePageChange = this.handlePageChange.bind(this);
    this.handlePerPageChange = this.handlePerPageChange.bind(this);
    this.handleInfoShow = this.handleInfoShow.bind(this);
    this.handleInfoClose = this.handleInfoClose.bind(this);
    this.handleMetadataShow = this.handleMetadataShow.bind(this);
    this.handleMetadataClose = this.handleMetadataClose.bind(this);
  }

  componentDidMount() {
    PublicStore.listen(this.onChange);
    // Fixed-height layout: the toolbar and the pagination strip are pinned and
    // only the entry list scrolls, so the outer content area must stop
    // scrolling. Same handshake RepoPubl/RepoReview/RepoEmbargo use.
    this.toggleSplitViewClass(true);
    this.fetchElements(this.collectionId(), 1, this.state.perPage);
  }

  componentWillUnmount() {
    PublicStore.unlisten(this.onChange);
    this.resizer.stop();
    this.toggleSplitViewClass(false);
  }

  // Only the bundle matters here: a different one arriving from the store means
  // the visitor navigated to another collection, so reload from its first page.
  onChange(state) {
    const next = state && state.selectEmbargo;
    if (!next || next.element_id === this.state.selectEmbargo?.element_id) return;
    this.setState(
      { selectEmbargo: next, element: null },
      () => this.fetchElements(next.element_id, 1, this.state.perPage)
    );
  }

  collectionId() {
    return this.state.selectEmbargo?.element_id || collectionIdFromLocation();
  }

  toggleSplitViewClass(on) {
    const mainContentArea = document.querySelector('.home-content-with-fixed-header');
    if (mainContentArea) mainContentArea.classList.toggle('has-split-view', on);
  }

  fetchElements(collectionId, page, perPage) {
    if (!collectionId) return;
    this.setState({ loading: true });
    EmbargoFetcher.fetchEmbargoElements(collectionId, page, perPage)
      .then((result) => {
        if (result.error) {
          this.setState({ loading: false });
          return;
        }
        this.setState((prev) => ({
          elements: result.elements || [],
          selectEmbargo: result.embargo || prev.selectEmbargo,
          currentUser: result.current_user,
          page: result.page || page,
          perPage: result.per_page || perPage,
          pages: result.total_pages || 1,
          totalElements: result.total_elements || 0,
          loading: false,
        }));
      })
      .catch((errorMessage) => {
        this.setState({ loading: false });
        console.log(errorMessage); // eslint-disable-line no-console
      });
  }

  handleSelectElement(el) {
    const { element } = this.state;
    if (isOpenElement(el, element)) {
      this.handleCloseElement();
      return;
    }
    const collectionId = this.collectionId();
    if (!collectionId) return;
    RepoLoadingActions.start();
    EmbargoFetcher.fetchEmbargoElement(collectionId, el)
      .then((result) => {
        RepoLoadingActions.stop();
        if (result && !result.error) this.setState({ element: result });
      })
      .catch((errorMessage) => {
        RepoLoadingActions.stop();
        console.log(errorMessage); // eslint-disable-line no-console
      });
  }

  handleCloseElement() {
    this.setState({ element: null });
  }

  handlePageChange(newPage) {
    const { page, pages, perPage } = this.state;
    if (newPage === page || newPage < 1 || newPage > Math.max(1, pages || 1)) return;
    this.fetchElements(this.collectionId(), newPage, perPage);
  }

  handlePerPageChange(newPerPage) {
    this.fetchElements(this.collectionId(), 1, newPerPage);
  }

  handleInfoShow() { this.setState({ showInfoModal: true }); }
  handleInfoClose() { this.setState({ showInfoModal: false }); }
  handleMetadataShow() { this.setState({ showMetadataModal: true }); }
  handleMetadataClose() { this.setState({ showMetadataModal: false }); }

  renderToolbar() {
    const { selectEmbargo, totalElements } = this.state;
    const taggableData = selectEmbargo?.taggable_data || {};
    const label = taggableData.label || '';
    const noEntries = totalElements === 0;

    return (
      <div className="repo-collection-header">
        <OverlayTrigger
          placement="bottom"
          overlay={<Tooltip id="tt-collection-label">The data on this page refers to this data collection</Tooltip>}
        >
          <div className="repo-collection-header-title">
            <span className="repo-collection-header-caption">Data collection</span>
            <span className="repo-collection-header-label">{label}</span>
            {totalElements > 0 && (
              <span className="repo-collection-header-count">
                {`${totalElements} ${totalElements === 1 ? 'publication' : 'publications'}`}
              </span>
            )}
          </div>
        </OverlayTrigger>
        <ButtonToolbar className="repo-collection-header-actions">
          {tipBtn('Metadata', (
            <Button
              size="sm"
              variant="outline-dark"
              disabled={noEntries}
              onClick={this.handleMetadataShow}
            >
              <i className="fa fa-file-code-o" aria-hidden="true" />
              &nbsp;Metadata
            </Button>
          ))}
          {tipBtn('Info and DOI', (
            <Button
              size="sm"
              variant="outline-dark"
              disabled={noEntries}
              onClick={this.handleInfoShow}
            >
              <i className="fa fa-users" aria-hidden="true" />
              &nbsp;Info and DOI
            </Button>
          ))}
          <DownloadZipBtn
            zipUrl={taggableData.zip_download_url}
            chemotionZipUrl={taggableData.chemotion_zip_url}
            publicationId={selectEmbargo?.id}
            buttonSize="sm"
          />
        </ButtonToolbar>
      </div>
    );
  }

  renderEntries() {
    const { elements, element, loading } = this.state;
    if (loading) {
      return <div className="repo-collection-placeholder">Loading entries&hellip;</div>;
    }
    if (elements.length === 0) {
      return <div className="repo-collection-placeholder">No published entries in this collection.</div>;
    }
    return (
      <div className={`repo-collection-grid${element ? ' repo-collection-grid-split' : ''}`}>
        {elements.map((el) => (
          <CollectionEntry
            key={`collection-entry-${el.type}-${el.id}`}
            el={el}
            active={isOpenElement(el, element)}
            onSelect={this.handleSelectElement}
          />
        ))}
      </div>
    );
  }

  renderPaginationFooter() {
    const { page, perPage, pages, totalElements } = this.state;
    const totalPages = Math.max(1, pages || 1);
    return (
      <div className="list-container-bottom d-flex align-items-center justify-content-between">
        <Form.Group className="d-flex align-items-center mb-0">
          <Form.Label className="mb-0 me-2">Show</Form.Label>
          <Form.Select
            size="sm"
            className="w-auto"
            aria-label="Items per page"
            value={perPage}
            onChange={(e) => this.handlePerPageChange(parseInt(e.target.value, 10))}
          >
            {PER_PAGE_OPTIONS.map((n) => <option key={n} value={n}>{n}</option>)}
          </Form.Select>
          <span className="ms-2 text-muted">{`of ${totalElements}`}</span>
        </Form.Group>
        <div className="d-flex align-items-center">
          <Button
            variant="light"
            size="sm"
            disabled={page <= 1}
            onClick={() => this.handlePageChange(page - 1)}
          >
            Prev
          </Button>
          <span className="mx-2">{`Page ${page} of ${totalPages}`}</span>
          <Button
            variant="light"
            size="sm"
            disabled={page >= totalPages}
            onClick={() => this.handlePageChange(page + 1)}
          >
            Next
          </Button>
        </div>
      </div>
    );
  }

  render() {
    const {
      element, selectEmbargo, showInfoModal, showMetadataModal,
    } = this.state;
    const collectionId = selectEmbargo?.element_id || 0;
    const label = selectEmbargo?.taggable_data?.label;
    const metadata = selectEmbargo?.metadata_xml || '';
    const isSplit = !!element;

    return (
      <Col xs={12} className="px-2">
        <div className="repo-collection-container">
          {/* Spans both panes, so the actions stay on one line with the detail open. */}
          {this.renderToolbar()}
          <div className="repo-collection-body">
            <div
              className="repo-collection-list-col"
              ref={this.resizer.listRef}
              style={this.resizer.listStyle(isSplit)}
            >
              <div className="repo-collection-list">
                {this.renderEntries()}
              </div>
              {this.renderPaginationFooter()}
            </div>
            {isSplit && <div {...this.resizer.handleProps('repo-collection-resizer')} />}
            {isSplit && (
              <div className="repo-collection-detail-col">
                <RepoCollectionDetails element={element} onClose={this.handleCloseElement} />
              </div>
            )}
          </div>
        </div>
        <InfoModal
          key="info-modal"
          showModal={showInfoModal}
          selectEmbargo={selectEmbargo}
          onCloseFn={this.handleInfoClose}
          editable
        />
        <MetadataModal
          key="metadata-modal"
          showModal={showMetadataModal}
          label={label}
          metadata={metadata}
          onCloseFn={this.handleMetadataClose}
          elementId={collectionId}
          elementType="Collection"
        />
      </Col>
    );
  }
}
