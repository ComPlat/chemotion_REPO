import expect from 'expect';

import { MissingPreviews, OrderPreviewObjs } from 'src/utilities/ReportHelper';

describe('OrderPreviewObjs', () => {
  it('orders the loaded previews by the selection', () => {
    const selected = [{ id: 2, type: 'reaction' }, { id: 1, type: 'sample' }];
    const loaded = [{ id: 1, type: 'sample' }, { id: 2, type: 'reaction' }];

    expect(OrderPreviewObjs([], selected, loaded)).toEqual([
      { id: 2, type: 'reaction' }, { id: 1, type: 'sample' },
    ]);
  });

  // An element from a collection the server did not search comes back missing.
  // An undefined entry here crashed the report store and left Preview and
  // Label empty.
  it('drops a selected element the server did not return', () => {
    const selected = [{ id: 2, type: 'reaction' }, { id: 3, type: 'reaction' }];
    const loaded = [{ id: 2, type: 'reaction' }];

    expect(OrderPreviewObjs([], selected, loaded)).toEqual([{ id: 2, type: 'reaction' }]);
  });
});

describe('MissingPreviews', () => {
  const targets = { sample: { checkedIds: [1, 2] }, reaction: { checkedIds: [3] } };

  it('names each requested element the server did not return', () => {
    const loaded = { samples: [{ id: 1 }], reactions: [] };
    const selected = [
      { id: 2, type: 'sample', short_label: 'KT-228' },
      { id: 3, type: 'reaction', short_label: 'KT-R12' },
    ];

    expect(MissingPreviews(targets, loaded, selected)).toEqual([
      { key: 'sample:2', label: 'KT-228' },
      { key: 'reaction:3', label: 'KT-R12' },
    ]);
  });

  it('falls back to type and id without a label', () => {
    const loaded = { samples: [{ id: 1 }, { id: 2 }], reactions: [] };

    expect(MissingPreviews(targets, loaded, [])).toEqual([{ key: 'reaction:3', label: 'reaction 3' }]);
  });

  it('is empty when everything loaded', () => {
    const loaded = { samples: [{ id: 1 }, { id: 2 }], reactions: [{ id: 3 }] };

    expect(MissingPreviews(targets, loaded)).toEqual([]);
  });
});
