import Aviator from 'aviator';
import alt from 'src/stores/alt/alt';
import EmbargoActions from 'src/repo/actions/EmbargoActions';
import PublicActions from 'src/repo/actions/PublicActions';

class EmbargoStore {
  constructor() {
    this.selectEmbargoId;
    this.bundles = [];
    this.selectType;
    this.selectState;
    this.searchType;
    this.searchValue;
    this.review_info == {};
    this.element = null;

    this.bindListeners({
      handleEmbargoMove: EmbargoActions.moveEmbargo,
      handleEmbargoAssign: EmbargoActions.assignEmbargo,
      handleEmbargoRelease: EmbargoActions.releaseEmbargo,
      handleEmbargoReleaseCancel: EmbargoActions.cancelEmbargoRelease,
      handleEmbargoDelete: EmbargoActions.deleteEmbargo,
      handleFetchBundles: EmbargoActions.fetchEmbargoBundle,
      handleRefreshEmbargoBundles: EmbargoActions.getEmbargoBundle,
      handleDisplayEmbargoElement: EmbargoActions.displayReviewEmbargo,
      handleGetEmbargoElements: EmbargoActions.getEmbargoElements,
      handleGetEmbargoElement: EmbargoActions.getEmbargoElement,
      handleClose: PublicActions.close,
    });
  }

  handleClose() {
    this.setState({ currentElement: null });
  }

  handleDisplayEmbargoElement(result) {
    if (result?.element?.review_info?.review_level === 0) {
      Aviator.navigate('/home/');
    } else {
      const elementType = (result.element.sample ? 'sample' : 'reaction');
      // A reaction carries its publication one level down, so reading it off
      // the element only ever worked for samples and left `review` empty -
      // which the review dialogs use to decide what can be submitted.
      const publication = (elementType === 'sample'
        ? result.element.publication
        : result.element.reaction?.publication) || {};
      this.setState({
        selectEmbargo: result.element.selectEmbargo,
        guestPage: 'embargo',
        elementType,
        queryId: result.id,
        currentElement: result.element,
        review: publication?.review || {},
        review_info: result.element?.review_info
      });
      Aviator.navigate(`/embargo/${elementType}/${result.id}`, { silent: true });
    }
  }

  handleGetEmbargoElement(results) {
    this.setState({ element: results })
  }


  // A release request answers with when the nightly release will run (an error
  // has already been shown by the fetcher); the refetched bundle list carries the
  // request, which turns the Release button into "Release scheduled". The bundle
  // stays open, so only the list is refetched: fetchEmbargoBundle would empty the
  // open bundle's submission list.
  handleEmbargoRelease({ result } = {}) {
    if (result?.release_request && result.message) alert(result.message);
    EmbargoActions.getEmbargoBundle();
  }

  // The refetched bundle list no longer carries the request, which brings the Release button back.
  handleEmbargoReleaseCancel({ result } = {}) {
    const text = result?.error || result?.message;
    if (text) alert(text);
    EmbargoActions.getEmbargoBundle();
  }

  // A deleted bundle is gone, so the whole embargo page starts over.
  handleEmbargoDelete() {
    EmbargoActions.fetchEmbargoBundle();
  }

  handleEmbargoAssign(result) {
    if (result.error) {
      alert(result.error);
    } else {
      alert(result.message);
      // refresh embargo list
      EmbargoActions.getEmbargoBundle();
      // refresh element list
      PublicActions.getElements(
        this.selectType, this.selectState, null, this.searchType,
        this.searchValue, this.page, this.perPage
      );
    }
  }

  handleEmbargoMove(results) {
    const { col_id, is_new_embargo, new_embargo, message } = results.result;
    if (is_new_embargo === true) {
      this.bundles.push(new_embargo);
    }
    alert(message);
    EmbargoActions.getEmbargoElements(col_id);
  }


  handleRefreshEmbargoBundles(result) {
    const cols = result.repository;
    const { current_user } = result;
    const bundles = [];
    if (cols && cols.length > 0) {
      cols.forEach((col) => {
        bundles.push(col);
      });
    }
    this.setState({ bundles, current_user });
  }
  handleFetchBundles(result) {
    const bundles = result.repository || [];
    // eslint-disable-next-line camelcase
    const { current_user } = result;
    this.setState({
      guestPage: 'embargo', bundles, current_user, elements: [], element: null
    });
  }

  handleGetEmbargoElements(results) {
    const {
      elements,
      current_user,
      embargo_id,
      embargo,
      page,
      per_page: perPage,
      total_pages: totalPages,
      total_elements: totalElements,
      state: filterState,
      state_counts: stateCounts,
    } = results;
    this.setState({
      selectEmbargoId: embargo_id,
      selectEmbargo: embargo,
      elements,
      element: null,
      currentUser: current_user,
      page: page || 1,
      perPage: perPage || 10,
      pages: totalPages || 1,
      totalElements: totalElements || (elements ? elements.length : 0),
      filterState: filterState || 'All',
      stateCounts: stateCounts || {},
    });
  }
}

export default alt.createStore(EmbargoStore, 'EmbargoStore');
