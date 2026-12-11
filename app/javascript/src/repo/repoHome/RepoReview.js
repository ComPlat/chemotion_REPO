import React, { Component } from 'react';
import {
  Table,
  Col,
  Row,
  Form,
  Button,
  Tooltip,
  OverlayTrigger,
  Card,
} from 'react-bootstrap';

import { RepoReviewModal, RepoCommentModal } from 'repo-review-ui';
import { Select } from 'src/components/common/Select';
import RepoReviewDetails from 'src/repo/repoHome/RepoReviewDetails';
import ReviewActions from 'src/repo/actions/ReviewActions';
import EmbargoActions from 'src/repo/actions/EmbargoActions';
import ReviewStore from 'src/repo/stores/ReviewStore';
import UserStore from 'src/stores/alt/stores/UserStore';
import RepositoryFetcher from 'src/repo/fetchers/RepositoryFetcher';
import RepoLoadingActions from 'src/repo/actions/RepoLoadingActions';
import { getFormattedISODateTime } from 'src/repo/chemrepo/date-utils';
import StateLabel from 'src/repo/chemrepo/common/StateLabel';
import SVGView from 'src/repo/chemrepo/SVGViewPan';
import { SchemeWord, ChecklistPanel } from 'src/repo/repoHome/RepoCommon';
import { ShowUserLabels, SearchUserLabels, UserLabel } from 'src/components/UserLabels';
import EmbargoBundleModal from 'src/repo/chemrepo/common/EmbargoBundleModal';
import SplitPaneResizer, { DEFAULT_LIST_WIDTH } from 'src/repo/chemrepo/common/SplitPaneResizer';
import RepoPaginationFooter from 'src/repo/chemrepo/common/RepoPaginationFooter';

const ctrlStyle = (type) => {
  const styles = {
    start: { borderRadius: '4px 0 0 4px', borderRight: 'none' },
    middle: { borderRadius: '0', borderRight: 'none' },
    end: { borderRadius: '0 4px 4px 0' },
  };

  const style = styles[type];
  if (!style) return {};

  return {
    control: (base) => ({
      ...base,
      ...style,
      minHeight: '38px',
    }),
  };
};

const renderElement = (e, currentElement, embargoBtn) => {
  if (e.type === 'Reaction') {
    const listClass = (currentElement !== null && currentElement.reaction && currentElement.reaction.id === e.id) ? 'list_focus_on' : 'list_focus_off';
    const schemeOnly = (e && e.scheme_only === true) || false;
    return (
      <tr
        key={e.id}
        className={listClass}
        onClick={() => ReviewActions.displayReviewReaction(e.id)}
      >
        <td style={{ position: 'relative' }} >
          <span className="review_element_label">
            <i className="icon-reaction" />{schemeOnly ? <SchemeWord /> : ''}&nbsp;{e.title}
          </span>
          &nbsp;By&nbsp;{e.published_by}&nbsp;at&nbsp;
          {getFormattedISODateTime(e.submit_at)}
          {(e.labels || []).map((l) => (
            <React.Fragment key={l.id}>&nbsp;<UserLabel {...l} /></React.Fragment>
          ))}
          &nbsp;{StateLabel(e.state)}&nbsp;{StateLabel(e.embargo)}
          &nbsp;{embargoBtn}
          <div style={{ paddingTop: '5px' }}>
            <ShowUserLabels element={e} />
          </div>
          <div>
            <SVGView svg={e.svg} type={e.type} className="molecule-mid" />
            <ChecklistPanel isReviewer={e.isReviewer} checklist={e.checklist} review_info={e?.review_info || {}}  />
          </div>
        </td>
      </tr>
    );
  }
  const listClass = (currentElement !== null && currentElement.sample && currentElement.sample.id === e.id) ? 'list_focus_on' : 'list_focus_off';
  return (
    <tr
      key={e.id}
      className={listClass}
      onClick={() => ReviewActions.displayReviewSample(e.id)}
    >
      <td style={{ position: 'relative' }}>
        <span className="review_element_label">
          <i className="icon-sample" />&nbsp;{e.title}
        </span>
        &nbsp;By&nbsp;{e.published_by}&nbsp;at&nbsp;
        {getFormattedISODateTime(e.submit_at)}
        {(e.labels || []).map((l) => (
          <React.Fragment key={l.id}>&nbsp;<UserLabel {...l} /></React.Fragment>
        ))}
        &nbsp;{StateLabel(e.state)}&nbsp;{StateLabel(e.embargo)}
        &nbsp;{embargoBtn}
        <div style={{ paddingTop: '5px' }}>
          <ShowUserLabels element={e} />
        </div>
        <div>
          <SVGView svg={e.svg} type={e.type} className="molecule-mid" />
          <ChecklistPanel isReviewer={e.isReviewer} checklist={e.checklist} review_info={e?.review_info || {}} />
        </div>
      </td>
    </tr>
  );
};

const defaultState = 'pending';

export default class RepoReview extends Component {
  constructor(props) {
    super(props);
    this.state = {
      page: 1,
      perPage: 10,
      elements: [],
      currentElement: null,
      showReviewModal: false,
      showCommentModal: false,
      reviewData: {},
      selectType: 'All',
      searchType: 'All',
      searchValue: '',
      listTypeOptions: [],
      selectState: defaultState,
      bundles: [],
      btnAction: '',
      field: '',
      orgInfo: '',
      showEmbargoModal: false,
      selectedElement: null,
      listWidth: DEFAULT_LIST_WIDTH,
    };
    this.resizer = new SplitPaneResizer(this);
    this.onChange = this.onChange.bind(this);
    this.handleElementSelection = this.handleElementSelection.bind(this);
    this.handleSelectType = this.handleSelectType.bind(this);
    this.handleSelectAdvValue = this.handleSelectAdvValue.bind(this);
    this.handleSearchNameInput = this.handleSearchNameInput.bind(this);
    this.onEmbargoBtnClick = this.onEmbargoBtnClick.bind(this);
    this.onEmbargoClose = this.onEmbargoClose.bind(this);
    this.onEmbargoConfirm = this.onEmbargoConfirm.bind(this);
    this.handleSubmitReview = this.handleSubmitReview.bind(this);
    this.handleReviewUpdate = this.handleReviewUpdate.bind(this);
    this.handleCommentUpdate = this.handleCommentUpdate.bind(this);
    this.setUserLabel = this.setUserLabel.bind(this);
    this.renderSearch = this.renderSearch.bind(this);
    this.renderSearchBar = this.renderSearchBar.bind(this);
  }

  componentDidMount() {
    ReviewStore.listen(this.onChange);
    ReviewActions.getElements.defer();
    EmbargoActions.getEmbargoBundle(); // added to ReviewStore
    // Same handshake RepoPubl and RepoCollection use: the page is a
    // fixed-height column whose list scrolls on its own, so the outer content
    // area must give up its scrollbar. Set for the whole visit, detail open or
    // not: otherwise the list-only view grows past the viewport and the
    // pagination strip below it scrolls out of sight.
    const mainContentArea = document.querySelector('.home-content-with-fixed-header');
    if (mainContentArea) mainContentArea.classList.add('has-split-view');
  }

  componentWillUnmount() {
    ReviewStore.unlisten(this.onChange);
    this.resizer.stop();
    const mainContentArea = document.querySelector('.home-content-with-fixed-header');
    if (mainContentArea) mainContentArea.classList.remove('has-split-view');
  }

  onChange(state) {
    this.setState(prevState => ({ ...prevState, ...state }));
  }

  handleSubmitReview(elementId, elementType, comment, btnAction, checklist, reviewComments){
    RepoLoadingActions.start();
    ReviewActions.reviewPublish(elementId, elementType, comment, btnAction, checklist, reviewComments);
  }

  handleReviewUpdate(e, col, rr) {
    const { review } = this.state;
    const checklist = rr.checklist || {};
    if (typeof (checklist[col]) === 'undefined') checklist[col] = {};
    checklist[col].status = e.target.checked;
    review.checklist = checklist;
    ReviewActions.updateReview(review);
  }

  handleCommentUpdate(elementId, elementType, field, commentInput, origInfo) {
    RepoLoadingActions.start();
    const cinfo = {};
    if (typeof (cinfo[field]) === 'undefined') {
      cinfo[field] = {};
    }
    cinfo[field].comment = commentInput;
    cinfo[field].origInfo = origInfo;
    ReviewActions.updateComment(elementId, elementType, cinfo);
  }

  setUserLabel(label) {
    const { userLabel } = this.state;
    this.setState({ userLabel: label });
    if (userLabel !== label) ReviewActions.setUserLabel(label);

    this.handleElementSelection('label', label);
  }


  handlePageChange(newPage) {
    const {
      pages, perPage, selectType, selectState, selectLabel, searchType, searchValue
    } = this.state;
    if (newPage >= 1 && newPage <= pages) {
      ReviewActions.getElements(
        selectType, selectState, selectLabel, searchType, searchValue,
        newPage, perPage
      );
    }
  }

  handlePerPageChange(newPerPage) {
    const {
      selectType, selectState, selectLabel, searchType, searchValue
    } = this.state;
    ReviewActions.getElements(
      selectType, selectState, selectLabel, searchType, searchValue,
      1, newPerPage
    );
  }

  onEmbargoBtnClick(e, element) {
    e.preventDefault();
    e.stopPropagation();
    this.setState({ showEmbargoModal: true, selectedElement: element });
  }

  onEmbargoClose() {
    this.setState({ showEmbargoModal: false, selectedElement: null });
  }

  onEmbargoConfirm(target) {
    const { selectedElement } = this.state;
    EmbargoActions.assignEmbargo(target.value, selectedElement);
    this.onEmbargoClose();
  }

  renderPaginationFooter() {
    const { page, perPage, pages } = this.state;
    return (
      <RepoPaginationFooter
        idPrefix="repo-review"
        className="list-container-bottom"
        page={page}
        totalPages={Math.max(1, pages || 1)}
        perPage={perPage}
        onPageChange={(next) => this.handlePageChange(next)}
        onPerPageChange={(next) => this.handlePerPageChange(next)}
      />
    );
  }

  handleSelectType(selected) {
    const { selectType, selectState, perPage, selectLabel } = this.state;
    const val = selected.value;
    if (val && (val === 'Submitter' || val === 'Embargo')) {
      RepositoryFetcher.fetchReviewSearchOptions(val, selectType, selectState).then((res) => {
        const options = res && res.result && res.result
          .map(u => ({ value: u.key, name: u.name, label: u.label }));
        this.setState({ listTypeOptions: options });
        ReviewActions.getElements(selectType, selectState, selectLabel, val, '', 1, perPage);
      }).catch((errorMessage) => {
        console.log(errorMessage);
      });
    } else {
      ReviewActions.getElements(selectType, selectState, selectLabel, val, '', 1, perPage);
    }
  }

  handleSearchNameInput(event) {
    const { value } = event.target;
    if (value) {
      this.setState({ searchValue: value });
    }
  }

  handleSelectAdvValue(selected) {
    const {
      perPage, selectType, selectState, selectLabel, searchType
    } = this.state;
    const val = selected.value;
    if (val) {
      this.setState({ page: 1, searchValue: val });
      ReviewActions.getElements(selectType, selectState, selectLabel, searchType, val, 1, perPage);
    }
  }

  handleElementSelection(t, event) {
    const { perPage, searchType, selectLabel, searchValue } = this.state;
    if (t === 'type') {
      this.setState({ selectType: event });
      ReviewActions.getElements(event, this.state.selectState, selectLabel, searchType, searchValue, 1, perPage);
    } else if (t === 'state') {
      this.setState({ selectState: event });
      ReviewActions.getElements(this.state.selectType, event, selectLabel, searchType, searchValue, 1, perPage);
    } else if (t === 'label') {
      ReviewActions.getElements(this.state.selectType, this.state.selectState, event, searchType, searchValue, 1, perPage);
    }
  }

  handleKeyDown(event) {
    const {
      perPage, selectType, selectState, selectLabel, searchType, searchValue
    } = this.state;
    switch (event.keyCode) {
      case 13: // Enter
        ReviewActions.getElements(selectType, selectState, selectLabel, searchType, searchValue, 1, perPage);
        event.preventDefault();
        break;
      default:
        break;
    }
  }

  loadValuesByType(input) {
    if (!input || input.length < 3) {
      return Promise.resolve({ options: [] });
    }
    return RepositoryFetcher.fetchReviewSearchValues(this.state.searchType, input)
      .then(res => ({
        options: res.result
          .map(u => ({
            value: u.key,
            name: u.name,
            label: u.label
          }))
      })).catch((errorMessage) => {
        console.log(errorMessage);
      });
  }

  renderSearchBar() {
    return (
      <div
        className="d-flex align-items-center w-100"
      >
        <div className="flex-grow-1">{this.renderSearch()}</div>
      </div>
    );
  }

  renderSearch() {
    const { searchType, searchValue, listTypeOptions, userLabel } = this.state;
    let searchValueTbl = null;

    const optSearchType = [
      { value: 'All', label: 'All' },
      { value: 'Samples', label: 'Samples' },
      { value: 'Reactions', label: 'Reactions' }
    ];
    const optSearchState = [
      { value: 'All', label: 'All' },
      { value: 'pending', label: 'pending' },
      { value: 'reviewed', label: 'reviewed' },
      { value: 'accepted', label: 'accepted' }
    ];

    this.listOptions = [
      { value: 'All', label: 'Filter by ...' },
      { value: 'Name', label: 'name' },
      { value: 'Embargo', label: 'embargo' },
      { value: 'Submitter', label: 'submitter' },
    ];

    switch (searchType) {
      case 'Embargo':
      case 'Submitter':
        searchValueTbl = (
          <Select
            simpleValue
            searchable
            options={listTypeOptions}
            placeholder="Select..."
            aria-label="Search value"
            valueKey="value"
            labelKey="label"
            onChange={this.handleSelectAdvValue}
            value={(listTypeOptions || []).find(({value}) => value === searchValue)}
            className="o-name"
            styles={ctrlStyle('end')}
          />
        );
        break;
      case 'Name':
        searchValueTbl = (
          <Form.Control
            type="text"
            placeholder="Name..."
            value={this.state.searchValue || ''}
            onChange={event => this.handleSearchNameInput(event)}
            onKeyDown={event => this.handleKeyDown(event)}
            style={{
              borderRadius: '0 4px 4px 0',
            }}
          />
        );
        break;
      default:
        searchValueTbl = null;
    }

    const searchTypeTbl = (
      <Select
        simpleValue
        searchable={false}
        options={this.listOptions}
        placeholder="Select search field"
        aria-label="Search field"
        clearable={false}
        valueKey="value"
        labelKey="label"
        onChange={this.handleSelectType}
        defaultValue="All"
        value={this.listOptions.find(({value}) => value === searchType)}
        className="o-author"
        styles={ctrlStyle(searchValueTbl ? 'middle' : 'end')}
      />
    );

    const searchTbl = (
      <div className="home-adv-search">
        <div className="d-flex align-items-stretch w-100">
          <div style={{ minWidth: '150px' }}>
            <Select
              simpleValue
              searchable={false}
              options={optSearchType}
              placeholder="Type"
              aria-label="Element type"
              clearable={false}
              valueKey="value"
              labelKey="label"
              onChange={(selected) => this.handleElementSelection('type', selected.value)}
              value={optSearchType.find(({value}) => value === this.state.selectType)}
              styles={ctrlStyle('start')}
            />
          </div>
          <div style={{ minWidth: '150px' }}>
            <Select
              simpleValue
              searchable={false}
              options={optSearchState}
              placeholder="State"
              aria-label="Review state"
              clearable={false}
              valueKey="value"
              labelKey="label"
              onChange={(selected) => this.handleElementSelection('state', selected.value)}
              value={optSearchState.find(({value}) => value === this.state.selectState)}
              styles={ctrlStyle('middle')}
            />
          </div>
          <div style={{ minWidth: '200px' }}><SearchUserLabels fnCb={this.setUserLabel} userLabel={userLabel} styles={ctrlStyle('middle')} includeReviewLabels /></div>
          <div style={{ minWidth: '200px' }}>{searchTypeTbl}</div>
          {searchValueTbl && (
            <div className="flex-grow-1" style={{ minWidth: '200px' }}>{searchValueTbl}</div>
          )}
        </div>
      </div>
    );

    return searchTbl;
  }

  renderReviewModal() {
    const { showReviewModal, review_info, review, currentElement, elementType, btnAction } = this.state;
    const obj = {};
    obj['review_info'] = review_info;
    obj['review'] = review;
    obj['btnAction'] = btnAction;
    obj['elementType'] = elementType;
    if (elementType === 'sample') {
      obj['elementId'] = currentElement?.sample?.id;
    } else {
      obj['elementId'] = currentElement?.reaction?.id;
    }

    const { sttEnabled } = this.props;

    return (
      <RepoReviewModal
        show={showReviewModal}
        data={obj}
        onSubmit={this.handleSubmitReview}
        onUpdate={this.handleReviewUpdate}
        onHide={() => this.setState({ showReviewModal: false })}
        sttEnabled={sttEnabled || false}
      />
    );
  }

  renderCommentModal() {
    const { showCommentModal, review_info, review, currentElement, elementType, btnAction, field, orgInfo } = this.state;
    const obj = {};
    obj['review_info'] = review_info;
    obj['field'] = field;
    obj['orgInfo'] = orgInfo;
    obj['review'] = review;
    obj['btnAction'] = btnAction;
    obj['elementType'] = elementType;
    if (elementType === 'sample') {
      obj['elementId'] = currentElement?.sample?.id;
    } else {
      obj['elementId'] = currentElement?.reaction?.id;
    }

    const { sttEnabled } = this.props;

    return (
      <RepoCommentModal
        show={showCommentModal}
        data={obj}
        onUpdate={this.handleCommentUpdate}
        onHide={() => this.setState({ showCommentModal: false })}
        sttEnabled={sttEnabled || false}
      />
    );
  }

  render() {
    const {
      elements, currentElement, bundles, showEmbargoModal, selectedElement, totalElements,
    } = this.state;
    const { currentUser } = UserStore.getState();
    const embargoBtn = (element) => {
      if (element.state === 'reviewed' && element.embargo === '' && element.submitter_id === currentUser.id) {
        return (
          <OverlayTrigger placement="bottom" overlay={<Tooltip id="moveEmbargo">Move to an embargoed bundle</Tooltip>}>
            <Button size="sm" onClick={e => this.onEmbargoBtnClick(e, element)}><i className="fa fa-exchange" aria-hidden="true" /></Button>
          </OverlayTrigger>
        );
      }
      return null;
    };
    const listClass = 'review-list-search';
    // The page is always a fixed-height column: the search bar stays pinned on
    // top and the body below it flex-fills what's left, so the list scrolls
    // internally and its pagination strip stays on screen. With a detail open
    // that body additionally splits into two independently scrolling panes.
    const splitView = !!currentElement;
    // X-Total spans every page. Fall back to what is loaded so the header never
    // reads 0 while rows are on screen (a response without the header, or the
    // first render before the fetch resolves).
    const count = totalElements ?? (elements || []).length;
    return (
      <div
        className={`repo-review-container${splitView ? ' repo-review-container-split' : ''}`}
        style={{ width: '100%', maxWidth: '2000px', margin: '0 auto' }}
      >
        <Row className="repo-review-header" style={{ width: '100%' }}>
          <Col md={12} sm={12}>
            <Card className="border-0 mb-2">
              <Card.Body className="p-2">{this.renderSearchBar()}</Card.Body>
            </Card>
          </Col>
        </Row>
        <Row className="repo-review-body" style={{ width: '100%' }}>
          <Col
            className="repo-review-list-col"
            md={splitView ? 4 : 12}
            ref={this.resizer.listRef}
            style={this.resizer.listStyle(splitView)}
          >
            {/* Result count above the list, as on the publication search page.
                It stays put while the list below it scrolls. */}
            <div className="review-list-header">
              <h4 className="review-list-count">
                {`${count} result${count === 1 ? '' : 's'}`}
              </h4>
            </div>
            {/* The list scrolls on its own, so it takes focus for keyboard scrolling. */}
            {/* eslint-disable-next-line jsx-a11y/no-noninteractive-tabindex */}
            <div className={listClass} tabIndex={0} role="region" aria-label="Submissions">
              <Table className="review-entries">
                <tbody>
                  {((typeof elements !== 'undefined' && elements) || []).map(
                    r => renderElement(r, currentElement, embargoBtn(r))
                  )}
                </tbody>
              </Table>
            </div>
            {this.renderPaginationFooter()}
          </Col>
          {splitView && (
            <div {...this.resizer.handleProps('repo-review-resizer')} />
          )}
          <Col className="review-element" md={splitView ? 8 : 0}>
            <RepoReviewDetails />
            <EmbargoBundleModal
              show={showEmbargoModal}
              onHide={this.onEmbargoClose}
              element={selectedElement}
              bundles={bundles}
              onConfirm={this.onEmbargoConfirm}
            />
          </Col>
        </Row>
        {this.renderReviewModal()}
        {this.renderCommentModal()}
      </div>
    );
  }
}
