import React, { Component } from 'react';
import PublicActions from 'src/repo/actions/PublicActions';
import PublicStore from 'src/repo/stores/PublicStore';
import RepoElementDetails from 'src/repo/repoHome/RepoElementDetails';
import RepoLoadingActions from 'src/repo/actions/RepoLoadingActions';
import PublicationSearchPage from 'src/repo/chemrepo/publicationSearch/PublicationSearchPage';
import SplitPaneResizer, { DEFAULT_LIST_WIDTH } from 'src/repo/chemrepo/common/SplitPaneResizer';

const isPubElementOf = (currentElement) => !!(((currentElement && currentElement.publication
  && currentElement.publication.published_at) || (
  currentElement && currentElement.published_samples
  && currentElement.published_samples.length > 0
  && currentElement.published_samples[0].published_at
)));

// Build a composite key identifying the currently displayed element so the
// results list can highlight the matching row. Reaction detail responses
// expose their own reaction id at the top level; molecule detail responses
// nest it under `molecule.id`. Prefixing with the element type keeps the two
// id spaces (reaction ids vs molecule ids) from colliding.
const selectedHitIdOf = (elementType, currentElement) => {
  if (!currentElement) return null;
  if (elementType === 'reaction' && currentElement.id != null) {
    return `Reaction-${currentElement.id}`;
  }
  const molecule = elementType === 'molecule' ? currentElement.molecule : null;
  if (molecule && molecule.id != null) {
    return `Sample-${molecule.id}`;
  }
  return null;
};

// The page owns a fixed-height layout whenever it is on screen (detail open or
// not), so the list scrolls internally and its pagination footer stays on
// screen. The class hands the outer content area's scrollbar over to the panes;
// without it the fixed-height column would grow past the viewport.
const toggleSplitViewClass = (on) => {
  const mainContentArea = document.querySelector(
    '.home-content-with-fixed-header',
  );
  if (mainContentArea) mainContentArea.classList.toggle('has-split-view', on);
};

export default class RepoPubl extends Component {
  constructor(props) {
    super(props);
    // The store can already hold an open publication before this view exists:
    // the welcome-page carousel, a deep link and a DOI redirect all run the
    // display action first, and Home only swaps this component in afterwards.
    // Seed from the store so the detail pane is there on the first paint —
    // subscribing in componentDidMount misses that initial emission.
    const { currentElement, elementType } = PublicStore.getState();
    this.state = {
      currentElement: currentElement || null,
      elementType: elementType || null,
      listWidth: DEFAULT_LIST_WIDTH,
    };
    this.resizer = new SplitPaneResizer(this);
    this.onChange = this.onChange.bind(this);
    this.handleResultClick = this.handleResultClick.bind(this);
  }

  componentDidMount() {
    PublicActions.selectPublicCollection.defer();
    PublicStore.listen(this.onChange);
    // The first paint already needs the class -- the list is fixed-height from
    // the start, and a store-seeded element renders split without any update.
    toggleSplitViewClass(true);
  }

  componentWillUnmount() {
    PublicStore.unlisten(this.onChange);
    this.resizer.stop();
    toggleSplitViewClass(false);
  }

  // Mirror the parts of PublicStore we route on.
  onChange(state) {
    if (!state) return;
    const next = {};
    if ('currentElement' in state) next.currentElement = state.currentElement;
    if ('elementType' in state) next.elementType = state.elementType;
    if (Object.keys(next).length > 0) this.setState(next);
  }

  handleResultClick(hit) {
    RepoLoadingActions.start();
    if (hit.elementType === 'Reaction') {
      PublicActions.displayReaction(hit.elementId);
    } else if (hit.elementType === 'Sample' && hit.moleculeId) {
      PublicActions.displayMolecule(hit.moleculeId, hit.id);
    } else {
      RepoLoadingActions.stop();
    }
  }

  render() {
    const { currentElement, elementType } = this.state;
    const isPubElement = isPubElementOf(currentElement);
    const selectedHitId = selectedHitIdOf(elementType, currentElement);

    // Keep ONE wrapper structure across both states so React never remounts
    // PublicationSearchPage when a detail opens/closes — a remount would wipe
    // its local search/filter state. We only toggle classes and append the
    // resizer + detail pane when a publication is open.
    const mainContent = (
      <div className={isPubElement ? 'repo-publ-split-view' : 'repo-publ-full-view'}>
        <div
          className={isPubElement ? 'repo-publ-split-list' : 'repo-publ-full-list'}
          ref={this.resizer.listRef}
          style={this.resizer.listStyle(isPubElement)}
        >
          <PublicationSearchPage
            onResultClick={this.handleResultClick}
            onPanelOpen={() => PublicActions.close()}
            detailOpen={isPubElement}
            selectedHitId={selectedHitId}
          />
        </div>
        {isPubElement && (
          <>
            <div {...this.resizer.handleProps('repo-publ-split-resizer')} />
            <div className="repo-publ-split-detail">
              <div className="public-element">
                <RepoElementDetails />
              </div>
            </div>
          </>
        )}
      </div>
    );

    // .repo-publ-container-fixed is the height carrier; the split view's own
    // rules hang off .repo-publ-split-view further in, so no extra class here.
    return (
      <div className="repo-publ-container repo-publ-container-fixed">
        <div className="repo-publ-layout">
          <div
            className="repo-publ-main"
            style={{
              position: 'relative',
              flex: 1,
              marginLeft: 0,
              marginRight: 0,
              minWidth: 0,
            }}
          >
            {mainContent}
          </div>
        </div>
      </div>
    );
  }
}
