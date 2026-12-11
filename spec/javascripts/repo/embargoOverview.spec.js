import expect from 'expect';
import React from 'react';
import ReactDOM from 'react-dom';
import { act } from 'react-dom/test-utils';
import RepoEmbargoOverview from 'src/repo/repoHome/RepoEmbargoOverview';

// A scheme-only reaction has no DOI, so element_dois leaves it out; the overview counts it from
// element_licenses, which lists every submission of the bundle.
describe('the embargo overview', () => {
  let container;

  beforeEach(() => {
    container = document.createElement('div');
    document.body.appendChild(container);
  });

  afterEach(() => {
    ReactDOM.unmountComponentAtNode(container);
    container.remove();
  });

  const bundle = (taggableData) => ({
    element_id: 1,
    state: 'pending',
    taggable_data: { label: 'AB_2026-12-10', creators: [], affiliations: {}, affiliation_ids: [], ...taggableData },
  });

  const counts = (taggableData) => {
    act(() => {
      ReactDOM.render(
        <RepoEmbargoOverview collections={[bundle(taggableData)]} currentUser={{ id: 1, is_reviewer: true }} />,
        container
      );
    });
    return Array.from(container.querySelectorAll('.status-block')).map((block) => [
      block.querySelector('.status-label').textContent,
      Array.from(block.querySelectorAll('.val-num')).map(n => Number(n.textContent)),
    ]);
  };

  it('counts scheme-only reactions with the other submissions', () => {
    const scheme = state => ({ element_type: 'Reaction', state, scheme_only: true, doi: null });
    const sample = { element_type: 'Sample', state: 'accepted', scheme_only: false, doi: '10.1/x' };

    expect(counts({
      element_dois: [sample],
      element_licenses: [scheme('pending'), scheme('accepted'), scheme('accepted'), sample],
    })).toEqual([['pending', [1, 0]], ['reviewed', [0, 0]], ['accepted', [2, 1]]]);
  });

  it('counts element_dois for a bundle not refreshed since the state was stored', () => {
    expect(counts({
      element_dois: [{ element_type: 'Sample', state: 'reviewed' }],
      element_licenses: [{ element_type: 'Sample' }, { element_type: 'Reaction', scheme_only: true }],
    })).toEqual([['pending', [0, 0]], ['reviewed', [0, 1]], ['accepted', [0, 0]]]);
  });
});
