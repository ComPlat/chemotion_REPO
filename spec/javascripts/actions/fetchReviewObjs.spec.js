import expect from 'expect';

import UIFetcher from 'src/fetchers/UIFetcher';
import { fetchReviewObjs } from 'src/stores/alt/actions/ReportActions';

// The report store's previews are looked up in "All" first, then only the ids
// it misses are looked up in the open collection.
describe('fetchReviewObjs', () => {
  const originalLoadReport = UIFetcher.loadReport;
  let requests;

  // Answers each request from its collection: "All" (no currentCollection)
  // holds sample 1, collection 7 holds sample 2.
  const stubLoadReport = () => {
    const byCollection = { all: [{ id: 1 }], 7: [{ id: 2 }] };
    UIFetcher.loadReport = (params) => {
      requests.push(params);
      const pool = byCollection[params.currentCollection?.id ?? 'all'] || [];
      const samples = pool.filter((s) => params.sample.checkedIds.includes(s.id));
      return Promise.resolve({ samples, reactions: [] });
    };
  };

  const targets = (sampleIds) => ({ sample: { checkedIds: sampleIds }, reaction: { checkedIds: [] } });

  beforeEach(() => {
    requests = [];
    stubLoadReport();
  });

  afterEach(() => {
    UIFetcher.loadReport = originalLoadReport;
  });

  // A report collects elements across collections, so an owned element outside
  // the open collection must still get its preview.
  it('keeps owned elements that are not in the open collection', async () => {
    const result = await fetchReviewObjs(targets([1, 2]), { id: 7, is_sync_to_me: true, children: [{}] });

    expect(result.samples.map((s) => s.id)).toEqual([1, 2]);
  });

  it('asks the open collection only for the ids "All" missed, with just its id and sync flag', async () => {
    await fetchReviewObjs(targets([1, 2]), { id: 7, is_sync_to_me: true, children: [{}] });

    expect(requests[1]).toEqual({
      sample: { checkedIds: [2] },
      reaction: { checkedIds: [] },
      currentCollection: { id: 7, is_sync_to_me: true },
    });
  });

  it('makes one request when "All" returns everything', async () => {
    await fetchReviewObjs(targets([1]), { id: 7 });

    expect(requests.length).toBe(1);
  });

  it('makes one request without an open collection', async () => {
    const result = await fetchReviewObjs(targets([1, 2]), undefined);

    expect(requests.length).toBe(1);
    expect(result.samples.map((s) => s.id)).toEqual([1]);
    expect(result.failed).toBe(false);
  });
});

describe('fetchReviewObjs when a request fails', () => {
  const originalLoadReport = UIFetcher.loadReport;

  afterEach(() => {
    UIFetcher.loadReport = originalLoadReport;
  });

  const targets = { sample: { checkedIds: [1, 2] }, reaction: { checkedIds: [] } };

  // loadReport resolves undefined on a 401/5xx; a TypeError here would skip the
  // dispatch that closes the loading spinner.
  it('resolves empty when the first request fails', async () => {
    UIFetcher.loadReport = () => Promise.resolve(undefined);

    const result = await fetchReviewObjs(targets, { id: 7 });

    expect(result).toEqual({ samples: [], reactions: [], failed: true });
  });

  it('keeps the owned previews when the second request fails', async () => {
    const answers = [{ samples: [{ id: 1 }], reactions: [] }, undefined];
    UIFetcher.loadReport = () => Promise.resolve(answers.shift());

    const result = await fetchReviewObjs(targets, { id: 7 });

    expect(result).toEqual({ samples: [{ id: 1 }], reactions: [], failed: true });
  });
});
