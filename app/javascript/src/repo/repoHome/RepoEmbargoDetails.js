import React, { Component } from 'react';
import EmbargoStore from 'src/repo/stores/EmbargoStore';
import EmbargoActions from 'src/repo/actions/EmbargoActions';
import RepoReactionDetails from 'src/repo/repoHome/RepoReactionDetails';
import RepoReviewModalHost from 'src/repo/repoHome/RepoReviewModalHost';
import RepoSampleDetails from 'src/repo/repoHome/RepoSampleDetails';

export default class RepoEmbargoDetails extends Component {
  constructor(props) {
    super(props);
    this.state = {
      element: props.element
    };

    this.onStoreChange = this.onStoreChange.bind(this);
  }

  componentDidMount() {
    EmbargoStore.listen(this.onStoreChange);
  }

  componentWillUnmount() {
    EmbargoStore.unlisten(this.onStoreChange);
  }

  onStoreChange(state) {
    this.setState(prevState => ({ ...prevState, ...state }));
  }

  elementId() {
    const { elementType, queryId } = this.state;
    const { currentElement } = this.props;
    if (queryId) return queryId;
    return elementType === 'reaction' ? currentElement?.reaction?.id : currentElement?.sample?.id;
  }

  // A review action changes the publication state, so reload the open element
  // (its buttons are driven by that state) and the bundle list next to it, whose
  // rows show the same state. The list reload keeps the detail open: the store
  // still holds currentElement, and only PublicActions.close clears it.
  refreshElement() {
    const {
      elementType, selectEmbargo, page, perPage, filterState,
    } = this.state;
    EmbargoActions.displayReviewEmbargo(elementType, this.elementId());
    if (selectEmbargo?.element_id) {
      EmbargoActions.getEmbargoElements(
        selectEmbargo.element_id, page || 1, perPage || 10, filterState || 'All'
      );
    }
  }

  switchTypeRender() {
    const { elementType, queryId } = this.state;
    const { currentElement } = this.props;

    if (typeof (currentElement) === 'undefined' || !currentElement) {
      return <span />;
    }
    switch (elementType) {
      case 'reaction':
        return (
          <RepoReactionDetails
            reaction={currentElement.reaction}
            canComment
            review_info={this.state.review_info}
            btnAction={this.state.btnAction}
            isReview={false}
            review={this.state.review}
            onRefresh={() => EmbargoActions.displayReviewEmbargo(
              'reaction',
              queryId ?? currentElement.reaction?.id,
            )}
          />);
      case 'sample':
        return (
          <RepoSampleDetails
            element={currentElement}
            canComment
            btnAction={this.state.btnAction}
            review_info={this.state.review_info}
            review={this.state.review}
            onRefresh={() => EmbargoActions.displayReviewEmbargo(
              'sample',
              queryId ?? currentElement.id,
            )}
          />);
      default: return <span />;
    }
  }

  render() {
    const { currentElement } = this.props;
    const { elementType, review, review_info: reviewInfo } = this.state;

    return (
      <div style={{ border: 'none' }}>
        {this.switchTypeRender()}
        {currentElement && (
          <RepoReviewModalHost
            elementId={this.elementId()}
            elementType={elementType}
            review={review}
            reviewInfo={reviewInfo}
            onRefresh={() => this.refreshElement()}
          />
        )}
      </div>);
  }
}
