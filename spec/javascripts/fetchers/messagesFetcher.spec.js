import expect from 'expect';
import MessagesFetcher from 'src/fetchers/MessagesFetcher';

// MessagesFetcher calls the bare `fetch` identifier, so it resolves to the
// global at call time and a plain stub is enough.
const respondWith = (status, body) => {
  global.fetch = () => Promise.resolve({
    ok: status >= 200 && status < 300,
    status,
    json: () => Promise.resolve(body),
  });
};

describe('MessagesFetcher', () => {
  const originalFetch = global.fetch;
  const originalLog = console.log;

  afterEach(() => {
    global.fetch = originalFetch;
    console.log = originalLog;
  });

  // `failed` lets NoticeButton tell a failed fetch from an empty inbox.
  ['fetchMessages', 'fetchSpectraMessages'].forEach((method) => {
    describe(method, () => {
      it('returns the messages the API sends', async () => {
        const messages = [{ id: 2 }, { id: 1 }];
        respondWith(200, { messages, version: 'application-abc.js' });

        const result = await MessagesFetcher[method](0);

        expect(result.messages).toEqual(messages);
        expect(result.failed).toBeUndefined();
      });

      it('returns an empty list when the session has expired', async () => {
        respondWith(401, { error: '401 Unauthorized' });

        const result = await MessagesFetcher[method](0);

        expect(result.messages).toEqual([]);
        expect(result.failed).toBe(true);
      });

      it('returns an empty list when the request fails', async () => {
        global.fetch = () => Promise.reject(new TypeError('Failed to fetch'));
        console.log = () => {}; // the fetcher logs the failure

        const result = await MessagesFetcher[method](0);

        expect(result.messages).toEqual([]);
        expect(result.failed).toBe(true);
      });
    });
  });
});
