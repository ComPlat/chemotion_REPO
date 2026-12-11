import expect from 'expect';
import sinon from 'sinon';
import RepositoryFetcher from 'src/repo/fetchers/RepositoryFetcher';
import NotificationActions from 'src/stores/alt/actions/NotificationActions';

const respondWith = (status, body, statusText = '') => {
  global.fetch = () => Promise.resolve({
    ok: status >= 200 && status < 300,
    status,
    statusText,
    json: () => (body === undefined ? Promise.reject(new SyntaxError('no JSON')) : Promise.resolve(body)),
  });
};

describe('RepositoryFetcher.createNewVersionJobMock', () => {
  const originalFetch = global.fetch;
  let notify;

  beforeEach(() => {
    notify = sinon.stub(NotificationActions, 'add');
  });

  afterEach(() => {
    global.fetch = originalFetch;
    notify.restore();
  });

  it('returns the New Versions collection the API sends', async () => {
    respondWith(201, { newVerCol: { id: 7 } });

    const result = await RepositoryFetcher.createNewVersionJobMock({ id: 1, type: 'samples' });

    expect(result).toEqual({ newVerCol: { id: 7 } });
    expect(notify.called).toBe(false);
  });

  it('reports the error the API sends and returns null', async () => {
    respondWith(401, { error: '401 Unauthorized' });

    const result = await RepositoryFetcher.createNewVersionJobMock({ id: 1, type: 'samples' });

    expect(result).toBe(null);
    expect(notify.firstCall.args[0].message).toEqual('Error: 401 Unauthorized');
  });

  it('reports a failure without a JSON body and returns null', async () => {
    respondWith(502, undefined, 'Bad Gateway');

    const result = await RepositoryFetcher.createNewVersionJobMock({ id: 1, type: 'samples' });

    expect(result).toBe(null);
    expect(notify.firstCall.args[0].message).toEqual('Error: Bad Gateway');
  });
});
