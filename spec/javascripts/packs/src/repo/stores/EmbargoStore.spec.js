import { describe, it, beforeEach, afterEach } from 'mocha';
import expect from 'expect';
import sinon from 'sinon';
import alt from 'src/stores/alt/alt';
import EmbargoActions from 'src/repo/actions/EmbargoActions';
import EmbargoFetcher from 'src/repo/fetchers/EmbargoFetcher';
import EmbargoStore from 'src/repo/stores/EmbargoStore';

const settle = () => new Promise((resolve) => { setTimeout(resolve, 0); });

const bundle = (taggableData = {}) => ({
  id: 101, element_id: 1, state: 'pending', taggable_data: { label: 'B_1', ...taggableData },
});

// A release request or its cancel leaves the bundle open, so its submission list has to survive
// the bundle-list refetch that brings the request (or its removal) to the toolbar.
describe('EmbargoStore after a release request or its cancel', () => {
  let request;

  beforeEach(async () => {
    alt.flush();
    request = { requested_by: 7, scheduled_for: '2026-11-26T22:00:00Z' };
    // The store calls the bare global alert, which spec/javascripts/setup.js copied off window.
    sinon.stub(global, 'alert');
    sinon.stub(EmbargoFetcher, 'fetchEmbargoElements')
      .resolves({ embargo_id: 1, embargo: bundle(), elements: [{ id: 10 }, { id: 11 }], page: 1 });
    EmbargoActions.getEmbargoElements(1);
    await settle();
  });

  afterEach(() => sinon.restore());

  it('keeps the open submission list when a release is requested', async () => {
    sinon.stub(EmbargoFetcher, 'releaseEmbargo').resolves({ message: 'scheduled', release_request: request });
    sinon.stub(EmbargoFetcher, 'fetchEmbargoCollections')
      .resolves({ repository: [bundle({ release_request: request })], current_user: { id: 7 } });

    EmbargoActions.releaseEmbargo(1);
    await settle();
    await settle();

    const state = EmbargoStore.getState();
    expect(state.elements.map((e) => e.id)).toEqual([10, 11]);
    expect(state.bundles[0].taggable_data.release_request).toEqual(request);
  });

  it('keeps the open submission list when a release is cancelled', async () => {
    sinon.stub(EmbargoFetcher, 'cancelEmbargoRelease').resolves({ message: 'cancelled' });
    sinon.stub(EmbargoFetcher, 'fetchEmbargoCollections')
      .resolves({ repository: [bundle()], current_user: { id: 7 } });

    EmbargoActions.cancelEmbargoRelease(1);
    await settle();
    await settle();

    const state = EmbargoStore.getState();
    expect(state.elements.map((e) => e.id)).toEqual([10, 11]);
    expect(state.bundles[0].taggable_data).not.toHaveProperty('release_request');
  });
});
