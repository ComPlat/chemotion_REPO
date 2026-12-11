import expect from 'expect';
import React from 'react';
import ReactDOM from 'react-dom';
import { act } from 'react-dom/test-utils';
import RepoEmbargo from 'src/repo/repoHome/RepoEmbargo';
import RepoEmbargoOverview from 'src/repo/repoHome/RepoEmbargoOverview';

// The review comments of a bundle are for its reviewers and submitters; the anonymous
// account a submitter generates for it reads the bundle without them.
const bundle = {
  element_id: 7,
  published_by: 2,
  taggable_data: {
    label: 'AB_2026-11-18',
    element_dois: [],
    affiliation_ids: [],
    affiliations: {},
  },
  review: {
    history: [{ comment: 'Please fix the NMR assignment' }],
    submitters: [2],
  },
};
const anonymous = {
  id: 3,
  type: 'Anonymous',
  is_reviewer: false,
  is_submitter: false,
};
const submitter = {
  id: 2,
  type: 'Person',
  is_reviewer: false,
  is_submitter: true,
};

describe('RepoEmbargoOverview', () => {
  let container;

  beforeEach(() => {
    container = document.createElement('div');
    document.body.appendChild(container);
  });

  afterEach(() => {
    ReactDOM.unmountComponentAtNode(container);
    container.remove();
  });

  const render = (currentUser, collections = [bundle]) => {
    act(() => {
      ReactDOM.render(
        <RepoEmbargoOverview
          collections={collections}
          currentUser={currentUser}
        />,
        container,
      );
    });
  };

  it('has no Comment column for an anonymous account', () => {
    render(anonymous, [{ ...bundle, review: {} }]);

    expect(
      container.querySelector('.embargo-table-header').textContent,
    ).not.toContain('Comment');
    expect(container.querySelector('.comment-col')).toBe(null);
    expect(
      container.querySelector('.repo-embargo-container.without-comments'),
    ).not.toBe(null);
  });

  it('shows a submitter the latest comment', () => {
    render(submitter);

    expect(
      container.querySelector('.embargo-table-header').textContent,
    ).toContain('Comment');
    expect(container.querySelector('.comment-col').textContent).toContain(
      'Please fix the NMR assignment',
    );
    expect(container.querySelector('.without-comments')).toBe(null);
  });
});

describe('RepoEmbargo bundle options', () => {
  const options = (currentUser, bundles) =>
    RepoEmbargo.prototype.renderBundleOptions
      .call({ state: { current_user: currentUser } }, bundles)
      .map((option) => option.value);

  // its bundle comes without the review, so without the submitters either
  it('offers an anonymous account its bundle', () => {
    expect(options(anonymous, [{ ...bundle, review: {} }])).toEqual([7]);
  });

  it('offers a user with no part in a bundle nothing', () => {
    expect(options({ id: 9, type: 'Person' }, [bundle])).toEqual([]);
  });
});
