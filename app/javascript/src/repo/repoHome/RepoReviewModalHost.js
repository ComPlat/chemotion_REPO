import React, { Component } from 'react';
import PropTypes from 'prop-types';
import { RepoReviewModal, RepoCommentModal } from 'repo-review-ui';
import PublicStore from 'src/repo/stores/PublicStore';
import ReviewStore from 'src/repo/stores/ReviewStore';
import ReviewActions from 'src/repo/actions/ReviewActions';
import RepoLoadingActions from 'src/repo/actions/RepoLoadingActions';
import RepositoryFetcher from 'src/repo/fetchers/RepositoryFetcher';

// The review buttons (Accept, Review, Revert, Decline, Comments) live in the
// button bar inside the element detail, but all they do is dispatch a
// ReviewAction — the page hosting the detail has to render the dialogs. The
// review page renders them itself; every other page showing a detail mounts
// this host, otherwise the buttons are visible but do nothing.
export default class RepoReviewModalHost extends Component {
  constructor(props) {
    super(props);
    // ReviewStore is a singleton shared with the review page, so start closed
    // instead of inheriting a flag left over from an earlier detail.
    this.state = {
      showReviewModal: false,
      showCommentModal: false,
      btnAction: '',
      field: '',
      orgInfo: '',
      review: props.review || {},
    };

    this.onStoreChange = this.onStoreChange.bind(this);
    this.handleSubmitReview = this.handleSubmitReview.bind(this);
    this.handleReviewUpdate = this.handleReviewUpdate.bind(this);
    this.handleCommentUpdate = this.handleCommentUpdate.bind(this);
  }

  componentDidMount() {
    ReviewStore.listen(this.onStoreChange);
  }

  componentDidUpdate(prevProps) {
    if (prevProps.review !== this.props.review) {
      this.setState({ review: this.props.review || {} });
    }
  }

  componentWillUnmount() {
    ReviewStore.unlisten(this.onStoreChange);
  }

  onStoreChange(state) {
    const {
      showReviewModal = false, showCommentModal = false, btnAction = '', field = '', orgInfo = '',
    } = state;
    this.setState({
      showReviewModal, showCommentModal, btnAction, field, orgInfo,
    });
  }

  // The checklist is only persisted when the dialog is submitted, so keep the
  // ticks in local state instead of routing them through ReviewStore (which
  // this page does not read from).
  handleReviewUpdate(e, col, rr) {
    const review = { ...(rr || this.state.review || {}) };
    const checklist = { ...(review.checklist || {}) };
    checklist[col] = { ...(checklist[col] || {}), status: e.target.checked };
    review.checklist = checklist;
    this.setState({ review });
  }

  handleSubmitReview(elementId, elementType, comment, btnAction, checklist, reviewComments) {
    const { onRefresh } = this.props;
    RepoLoadingActions.start();
    RepositoryFetcher
      .repoReviewPublish(elementId, elementType, comment, btnAction, checklist, reviewComments)
      .then((result) => {
        if (result?.review) this.setState({ review: result.review });
        ReviewActions.handleReviewModal(false, '');
        if (typeof onRefresh === 'function') onRefresh();
      })
      .catch(err => console.log(err)) // eslint-disable-line no-console
      .finally(() => RepoLoadingActions.stop());
  }

  handleCommentUpdate(elementId, elementType, field, commentInput, origInfo) {
    const { onRefresh } = this.props;
    RepoLoadingActions.start();
    const cinfo = { [field]: { comment: commentInput, origInfo } };
    RepositoryFetcher.updateComment(elementId, elementType, cinfo)
      .then((result) => {
        if (result?.review) this.setState({ review: result.review });
        ReviewActions.handleCommentModal(false, '', '', '');
        if (typeof onRefresh === 'function') onRefresh();
      })
      .catch(err => console.log(err)) // eslint-disable-line no-console
      .finally(() => RepoLoadingActions.stop());
  }

  render() {
    const {
      showReviewModal, showCommentModal, btnAction, field, orgInfo, review,
    } = this.state;
    const { elementId, elementType, reviewInfo } = this.props;
    if (!elementId) return null;

    const { sttEnabled } = PublicStore.getState();
    const data = {
      elementId, elementType, btnAction, review, review_info: reviewInfo,
    };

    return (
      <>
        <RepoReviewModal
          show={showReviewModal}
          data={data}
          onSubmit={this.handleSubmitReview}
          onUpdate={this.handleReviewUpdate}
          onHide={() => ReviewActions.handleReviewModal(false, '')}
          sttEnabled={sttEnabled || false}
        />
        <RepoCommentModal
          show={showCommentModal}
          data={{ ...data, field, orgInfo }}
          onUpdate={this.handleCommentUpdate}
          onHide={() => ReviewActions.handleCommentModal(false, '', '', '')}
          sttEnabled={sttEnabled || false}
        />
      </>
    );
  }
}

RepoReviewModalHost.propTypes = {
  elementId: PropTypes.number,
  elementType: PropTypes.string,
  review: PropTypes.object,
  reviewInfo: PropTypes.object,
  onRefresh: PropTypes.func,
};

RepoReviewModalHost.defaultProps = {
  elementId: null,
  elementType: '',
  review: {},
  reviewInfo: {},
  onRefresh: null,
};
