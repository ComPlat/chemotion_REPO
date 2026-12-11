import expect from 'expect';
import sinon from 'sinon';
import RepositoryFetcher from 'src/repo/fetchers/RepositoryFetcher';
import CollaboratorFetcher from 'src/repo/fetchers/CollaboratorFetcher';
import UsersFetcher from 'src/fetchers/UsersFetcher';

// The Authors & Reviewers modal checks only `result.error`, so these fetchers resolve to the
// server's JSON -- an error answer included -- or to { error } when the request itself failed.
const fetchers = [
  ['RepositoryFetcher.saveRepoAuthors', () => RepositoryFetcher.saveRepoAuthors({}),
    'The authors could not be saved. Please try again.'],
  ['UsersFetcher.findAndCreateAff', () => UsersFetcher.findAndCreateAff({}),
    'The affiliation could not be added. Please try again.'],
  ['CollaboratorFetcher.loadOrcidByUserId', () => CollaboratorFetcher.loadOrcidByUserId({ ids: [1] }),
    'The ORCID iDs could not be loaded. Please try again.'],
  ['CollaboratorFetcher.loadProfileAffiliations', () => CollaboratorFetcher.loadProfileAffiliations({ ids: [1] }),
    'Could not load the profile. Please try again.'],
];

const respondWith = (status, json) => {
  global.fetch = () => Promise.resolve({ ok: status < 300, status, json });
};

fetchers.forEach(([name, call, message]) => {
  describe(name, () => {
    const originalFetch = global.fetch;

    beforeEach(() => { sinon.stub(console, 'log'); });

    afterEach(() => {
      global.fetch = originalFetch;
      sinon.restore();
    });

    it('resolves to the JSON the server sends, an error included', async () => {
      respondWith(401, () => Promise.resolve({ error: '401 Unauthorized' }));

      expect(await call()).toEqual({ error: '401 Unauthorized' });
    });

    it('resolves to { error } for an answer that is not JSON', async () => {
      respondWith(502, () => Promise.reject(new SyntaxError('Unexpected token <')));

      expect(await call()).toEqual({ error: message });
    });

    it('resolves to { error } when the request fails', async () => {
      global.fetch = () => Promise.reject(new TypeError('Failed to fetch'));

      expect(await call()).toEqual({ error: message });
    });
  });
});
