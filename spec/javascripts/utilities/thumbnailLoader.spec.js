import expect from 'expect';

import createThumbnailLoader from '../../../app/javascript/src/utilities/thumbnailLoader';

const NOT_AVAILABLE = '/images/wild_card/not_available.svg';

// The loader flushes its batch on a setTimeout(0), so let the macrotask queue
// drain before asserting on what went over the wire.
const settle = () => new Promise((resolve) => { setTimeout(resolve, 0); });

describe('createThumbnailLoader', () => {
  it('coalesces the ids requested in one tick into a single bulk call', async () => {
    const manyCalls = [];
    const oneCalls = [];
    const load = createThumbnailLoader({
      fetchOne: (id) => { oneCalls.push(id); return Promise.resolve('single'); },
      fetchMany: (ids) => {
        manyCalls.push(ids);
        return Promise.resolve({ thumbnails: ids.map((id) => ({ id, thumbnail: `b64-${id}` })) });
      },
    });

    const srcs = await Promise.all([load(1), load(2), load(3)]);

    expect(manyCalls).toEqual([[1, 2, 3]]);
    expect(oneCalls).toEqual([]);
    expect(srcs).toEqual([
      'data:image/png;base64,b64-1',
      'data:image/png;base64,b64-2',
      'data:image/png;base64,b64-3',
    ]);
  });

  it('serves a repeated id from cache instead of refetching', async () => {
    let calls = 0;
    const load = createThumbnailLoader({
      fetchOne: () => Promise.resolve('single'),
      fetchMany: (ids) => {
        calls += 1;
        return Promise.resolve({ thumbnails: ids.map((id) => ({ id, thumbnail: 'b64' })) });
      },
    });

    await load(7);
    await settle();
    const second = await load(7);

    expect(calls).toBe(1);
    expect(second).toBe('data:image/png;base64,b64');
  });

  it('refetches when the attachment version changes', async () => {
    const seen = [];
    const load = createThumbnailLoader({
      fetchOne: () => Promise.resolve('single'),
      fetchMany: (ids) => {
        seen.push(ids);
        return Promise.resolve({ thumbnails: ids.map((id) => ({ id, thumbnail: 'b64' })) });
      },
    });

    await load(7, '2026-01-01');
    await settle();
    await load(7, '2026-02-02');

    expect(seen).toEqual([[7], [7]]);
  });

  it('falls back to the single fetch for ids the bulk response omits', async () => {
    const oneCalls = [];
    const load = createThumbnailLoader({
      fetchOne: (id) => { oneCalls.push(id); return Promise.resolve(`solo-${id}`); },
      fetchMany: () => Promise.resolve({ thumbnails: [{ id: 1, thumbnail: 'b64-1' }, null] }),
    });

    const srcs = await Promise.all([load(1), load(2)]);

    expect(oneCalls).toEqual([2]);
    expect(srcs).toEqual(['data:image/png;base64,b64-1', 'data:image/png;base64,solo-2']);
  });

  it('falls back to single fetches when the bulk call rejects', async () => {
    const oneCalls = [];
    const load = createThumbnailLoader({
      fetchOne: (id) => { oneCalls.push(id); return Promise.resolve(`solo-${id}`); },
      fetchMany: () => Promise.reject(new Error('boom')),
    });

    const srcs = await Promise.all([load(1), load(2)]);

    expect(oneCalls).toEqual([1, 2]);
    expect(srcs).toEqual(['data:image/png;base64,solo-1', 'data:image/png;base64,solo-2']);
  });

  it('does not cache a failure, so a later mount retries', async () => {
    let calls = 0;
    const load = createThumbnailLoader({
      fetchOne: () => {
        calls += 1;
        return calls === 1 ? Promise.reject(new Error('boom')) : Promise.resolve('b64');
      },
    });

    const first = await load(9);
    await settle();
    const second = await load(9);

    expect(first).toBe(NOT_AVAILABLE);
    expect(second).toBe('data:image/png;base64,b64');
    expect(calls).toBe(2);
  });

  it('skips batching when no bulk fetcher is given', async () => {
    const oneCalls = [];
    const load = createThumbnailLoader({
      fetchOne: (id) => { oneCalls.push(id); return Promise.resolve(`solo-${id}`); },
    });

    await Promise.all([load(1), load(2), load(1)]);

    expect(oneCalls).toEqual([1, 2]);
  });

  // A thumbnail rebuilt on the server keeps the attachment's id and updated_at.
  it('fetches a forgotten id again, whatever version it was cached under', async () => {
    const oneCalls = [];
    const load = createThumbnailLoader({
      fetchOne: (id) => { oneCalls.push(id); return Promise.resolve(`b64-${oneCalls.length}`); },
    });
    await Promise.all([load(1, 'v1'), load(2, 'v1')]);

    load.forget([1]);
    const again = await load(1, 'v1');
    await load(2, 'v1');

    expect(oneCalls).toEqual([1, 2, 1]);
    expect(again).toBe('data:image/png;base64,b64-3');
  });
});
