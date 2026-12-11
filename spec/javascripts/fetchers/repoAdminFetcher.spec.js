import expect from 'expect';
import RepoAdminFetcher from 'src/repo/fetchers/RepoAdminFetcher';

const response = (status, json) =>
  Promise.resolve({
    ok: status < 400,
    status,
    statusText: `status ${status}`,
    json,
  });

describe('RepoAdminFetcher', () => {
  const originalFetch = global.fetch;
  let calls;

  beforeEach(() => {
    calls = [];
    global.fetch = (url, options) => {
      calls.push({ url, options });
      return response(200, () => Promise.resolve([]));
    };
  });

  afterEach(() => {
    global.fetch = originalFetch;
  });

  it('encodes the user search term', async () => {
    await RepoAdminFetcher.searchUsers('a&b c');

    expect(calls[0].url).toBe('/api/v1/repo_admin/users?query=a%26b%20c');
  });

  // The editor posts its whole row; the API only declares the affiliation fields and quiet.
  it('sends only the affiliation fields and quiet, with a cleared date as blank', async () => {
    const { update } = RepoAdminFetcher.userAffiliationsFetcher(7);

    await update({
      id: 3,
      user_id: 7,
      disabled: true,
      organization: 'KIT',
      department: 'IBCS',
      from: '2024-03',
      to: null,
    });

    expect(calls[0].url).toBe('/api/v1/repo_admin/users/7/affiliations/3');
    expect(calls[0].options.method).toBe('PUT');
    expect(JSON.parse(calls[0].options.body)).toEqual({
      organization: 'KIT',
      country: '',
      department: 'IBCS',
      group: '',
      from: '2024-03',
      to: '',
      quiet: true,
    });
  });

  it('asks the API to email the user when not quiet', async () => {
    const { create, remove } = RepoAdminFetcher.userAffiliationsFetcher(7, {
      quiet: false,
    });

    await create({ organization: 'KIT' });
    await remove(3);

    expect(calls[0].options.method).toBe('POST');
    expect(JSON.parse(calls[0].options.body).quiet).toBe(false);
    expect(calls[1].url).toBe(
      '/api/v1/repo_admin/users/7/affiliations/3?quiet=false',
    );
    expect(calls[1].options.method).toBe('DELETE');
  });

  it('removes quietly by default', async () => {
    const { remove } = RepoAdminFetcher.userAffiliationsFetcher(7);

    await remove(3);

    expect(calls[0].url).toBe(
      '/api/v1/repo_admin/users/7/affiliations/3?quiet=true',
    );
  });

  it('rejects with the API error message', async () => {
    global.fetch = () =>
      response(400, () =>
        Promise.resolve({ error: '400 "to" must not be before "from"' }),
      );
    const { create } = RepoAdminFetcher.userAffiliationsFetcher(7);

    await expect(create({ organization: 'KIT' })).rejects.toThrow(
      'must not be before',
    );
  });

  it('rejects with the status when there is neither message nor status text', async () => {
    global.fetch = () =>
      Promise.resolve({
        ok: false,
        status: 502,
        statusText: '',
        json: () => Promise.reject(new SyntaxError('not JSON')),
      });

    await expect(RepoAdminFetcher.searchUsers('ada')).rejects.toThrow(
      'Request failed (502)',
    );
  });

  it('resolves a deletion without reading a body', async () => {
    global.fetch = () =>
      response(204, () => Promise.reject(new SyntaxError('no body')));
    const { remove } = RepoAdminFetcher.userAffiliationsFetcher(7);

    expect(await remove(3)).toBeNull();
  });
});
