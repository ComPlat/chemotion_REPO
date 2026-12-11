import expect from 'expect';

const FETCHER_PATH = require.resolve('../../../app/javascript/src/fetchers/UIFetcher');

// Warm the dependency tree at load time. Re-requiring below only re-executes
// UIFetcher itself, so no single case pays for compiling the models it pulls in
// and trips the default 2s timeout.
require(FETCHER_PATH);

// fetchNMRDisplayerHost memoises in module scope, so each case needs its own
// copy of the module rather than a leftover memo from the previous one.
const freshUIFetcher = () => {
  delete require.cache[FETCHER_PATH];
  return require(FETCHER_PATH).default; // eslint-disable-line global-require
};

// UIFetcher calls the bare `fetch` identifier, so it resolves to the global at
// call time and a plain stub is enough — no request mocking library needed.
const stubFetch = (impl) => {
  const calls = [];
  global.fetch = (url, opts) => {
    calls.push(url);
    return impl(url, opts);
  };
  return calls;
};

const jsonResponse = (body) => Promise.resolve({ json: () => Promise.resolve(body) });

describe('UIFetcher.fetchNMRDisplayerHost', () => {
  const originalFetch = global.fetch;

  afterEach(() => {
    global.fetch = originalFetch;
  });

  it('issues one request for concurrent callers and reuses it afterwards', async () => {
    const UIFetcher = freshUIFetcher();
    const calls = stubFetch(() => jsonResponse({ nmrium_url: 'https://nmrium.example' }));

    const [a, b] = await Promise.all([
      UIFetcher.fetchNMRDisplayerHost(),
      UIFetcher.fetchNMRDisplayerHost(),
    ]);
    const c = await UIFetcher.fetchNMRDisplayerHost();

    expect(calls.length).toBe(1);
    expect(a.nmrium_url).toBe('https://nmrium.example');
    expect(b).toBe(a);
    expect(c).toBe(a);
  });

  it('does not remember a rejected request, so the next mount retries', async () => {
    const UIFetcher = freshUIFetcher();
    let attempt = 0;
    const calls = stubFetch(() => {
      attempt += 1;
      return attempt === 1
        ? Promise.reject(new Error('gateway down'))
        : jsonResponse({ nmrium_url: 'https://nmrium.example' });
    });

    const first = await UIFetcher.fetchNMRDisplayerHost();
    const second = await UIFetcher.fetchNMRDisplayerHost();

    expect(first).toEqual({});
    expect(second.nmrium_url).toBe('https://nmrium.example');
    expect(calls.length).toBe(2);
  });

  it('does not remember a response without a url', async () => {
    const UIFetcher = freshUIFetcher();
    let attempt = 0;
    const calls = stubFetch(() => {
      attempt += 1;
      return jsonResponse(attempt === 1 ? {} : { nmrium_url: 'https://nmrium.example' });
    });

    const first = await UIFetcher.fetchNMRDisplayerHost();
    const second = await UIFetcher.fetchNMRDisplayerHost();

    expect(first).toEqual({});
    expect(second.nmrium_url).toBe('https://nmrium.example');
    expect(calls.length).toBe(2);
  });
});
