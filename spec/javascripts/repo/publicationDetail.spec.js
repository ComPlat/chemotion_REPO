import expect from 'expect';

const AVIATOR_PATH = require.resolve('aviator');
const FETCHER_PATH = require.resolve('../../../app/javascript/src/repo/fetchers/PublicFetcher');
const ACTIONS_PATH = require.resolve('../../../app/javascript/src/repo/actions/PublicActions');
const STORE_PATH = require.resolve('../../../app/javascript/src/repo/stores/PublicStore');
const REPO_PUBL_PATH = require.resolve('../../../app/javascript/src/repo/repoHome/RepoPubl');

// Warm the dependency tree at load time so no single case pays for compiling
// react-bootstrap and the alt stores and trips the default 2s timeout.
const Aviator = require(AVIATOR_PATH);
const PublicFetcher = require(FETCHER_PATH).default;
const PublicActions = require(ACTIONS_PATH).default;
const PublicStore = require(STORE_PATH).default;
const RepoPubl = require(REPO_PUBL_PATH).default;

// Let the promise chain inside the display action settle before asserting.
const flush = () => new Promise((resolve) => { setTimeout(resolve, 0); });

const moleculeData = {
  molecule: { id: 11261 },
  published_samples: [
    { sample_id: 165611, doi: '10.14272/BQEBQCLTZBZZJG-UHFFFAOYSA-N.2', published_at: '2026-08-10T12:14:18.697Z' },
  ],
};

const reactionData = {
  id: 19810,
  publication: { published_at: '2026-08-10T12:12:21.233Z', taggable_data: { scheme_only: false } },
};

describe('opening a publication from outside the publications page', () => {
  const original = {
    navigate: Aviator.navigate,
    fetchMolecule: PublicFetcher.fetchMolecule,
    fetchReaction: PublicFetcher.fetchReaction,
    fetchPublicMolecules: PublicFetcher.fetchPublicMolecules,
    fetchPublicReactions: PublicFetcher.fetchPublicReactions,
  };
  let listFetches = [];

  beforeEach(() => {
    listFetches = [];
    Aviator.navigate = () => {};
    PublicFetcher.fetchMolecule = () => Promise.resolve(moleculeData);
    PublicFetcher.fetchReaction = () => Promise.resolve(reactionData);
    PublicFetcher.fetchPublicMolecules = () => {
      listFetches.push('molecules');
      return Promise.resolve({});
    };
    PublicFetcher.fetchPublicReactions = () => {
      listFetches.push('reactions');
      return Promise.resolve({});
    };
  });

  afterEach(() => {
    Object.assign(Aviator, { navigate: original.navigate });
    Object.assign(PublicFetcher, original);
    delete PublicFetcher.navigate;
  });

  // The welcome-page carousel, deep links and DOI redirects all display the
  // element before Home swaps in RepoPubl, so RepoPubl mounts after the only
  // store emission it would have heard.
  it('seeds a freshly mounted RepoPubl with the molecule already in the store', async () => {
    PublicActions.displayMolecule(11261);
    await flush();

    expect(PublicStore.getState().currentElement).toBe(moleculeData);
    const publ = new RepoPubl({ listType: 'sample' });
    expect(publ.state.currentElement).toBe(moleculeData);
    expect(publ.state.elementType).toBe('molecule');
  });

  it('seeds a freshly mounted RepoPubl with the reaction already in the store', async () => {
    PublicActions.displayReaction(19810);
    await flush();

    expect(PublicStore.getState().currentElement).toBe(reactionData);
    const publ = new RepoPubl({ listType: 'reaction' });
    expect(publ.state.currentElement).toBe(reactionData);
    expect(publ.state.elementType).toBe('reaction');
  });

  // Displaying one element used to kick off a full legacy list fetch whose
  // response was the emission that finally revealed the detail pane. That made
  // the detail wait seconds on a request nothing renders, and never show at all
  // when it failed.
  it('does not fetch a publication list to display one element', async () => {
    PublicActions.displayMolecule(11261);
    await flush();
    PublicActions.displayReaction(19810);
    await flush();

    expect(listFetches).toEqual([]);
  });
});
