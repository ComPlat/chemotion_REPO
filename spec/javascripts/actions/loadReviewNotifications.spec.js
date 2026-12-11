import expect from 'expect';

import UIFetcher from 'src/fetchers/UIFetcher';
import NotificationActions from 'src/stores/alt/actions/NotificationActions';
import ReportActions from 'src/stores/alt/actions/ReportActions';

// Preview and Label re-request the missing ids on every tab switch, so the
// warning must not come back each time; a failed request is an error, not a
// list of elements without preview.
describe('ReportActions.loadReview notifications', () => {
  const originalLoadReport = UIFetcher.loadReport;
  const originalAdd = NotificationActions.add;
  let toasts;

  const flush = () => new Promise((resolve) => { setTimeout(resolve, 0); });

  const reportState = {
    selectedObjTags: { sampleIds: [1, 2], reactionIds: [] },
    defaultObjTags: { sampleIds: [], reactionIds: [] },
    previewObjs: [],
    selectedObjs: [{ id: 2, type: 'sample', short_label: 'KT-228' }],
  };

  beforeEach(() => {
    toasts = [];
    NotificationActions.add = (n) => toasts.push(n);
    ReportActions.reset();
  });

  afterEach(() => {
    UIFetcher.loadReport = originalLoadReport;
    NotificationActions.add = originalAdd;
  });

  it('warns about an element once, not on every reload', async () => {
    UIFetcher.loadReport = () => Promise.resolve({ samples: [{ id: 1 }], reactions: [] });

    ReportActions.loadReview({ reportState });
    await flush();
    ReportActions.loadReview({ reportState });
    await flush();

    expect(toasts.map((t) => t.level)).toEqual(['warning']);
    expect(toasts[0].message).toContain('KT-228');
  });

  it('warns again after the report is reset', async () => {
    UIFetcher.loadReport = () => Promise.resolve({ samples: [{ id: 1 }], reactions: [] });

    ReportActions.loadReview({ reportState });
    await flush();
    ReportActions.reset();
    ReportActions.loadReview({ reportState });
    await flush();

    expect(toasts.length).toBe(2);
  });

  it('reports a failed request as an error instead of listing elements', async () => {
    UIFetcher.loadReport = () => Promise.resolve(undefined);

    ReportActions.loadReview({ reportState });
    await flush();

    expect(toasts.map((t) => t.level)).toEqual(['error']);
    expect(toasts[0].message).not.toContain('KT-228');
  });
});
