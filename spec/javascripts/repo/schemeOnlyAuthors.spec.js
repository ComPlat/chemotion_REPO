import expect from 'expect';
import React from 'react';
import ReactDOM from 'react-dom';
import { act } from 'react-dom/test-utils';
import RepoReactionDetails from 'src/repo/repoHome/RepoReactionDetails';

// A scheme-only reaction gets no DOI, but its contributor, authors and affiliations are stored and
// shown on its page like any other's, so its review offers the same Authors & Reviewers editor.
describe('the review of a reaction', () => {
  const originalFetch = global.fetch;
  const originalGetContext = window.HTMLCanvasElement.prototype.getContext;
  let container;

  // The QR code draws on a canvas, which jsdom lacks, and the page fetches images on mount.
  beforeEach(() => {
    global.fetch = () => new Promise(() => {});
    window.HTMLCanvasElement.prototype.getContext = () => null;
    container = document.createElement('div');
    document.body.appendChild(container);
  });

  afterEach(() => {
    ReactDOM.unmountComponentAtNode(container);
    container.remove();
    global.fetch = originalFetch;
    window.HTMLCanvasElement.prototype.getContext = originalGetContext;
  });

  const reaction = (schemeOnly) => ({
    id: 5,
    isReviewer: true,
    isLogin: true,
    infos: {},
    publication: {
      id: 9,
      state: 'pending',
      taggable_data: {
        scheme_only: schemeOnly,
        author_ids: [1],
        creators: [{ id: 1, name: 'Au Thor', affiliationIds: [] }],
      },
    },
    container: { children: [{ container_type: 'analyses', children: [] }] },
    products: [],
    starting_materials: [],
    reactants: [],
    solvents: [],
    temperature: { userText: '', valueUnit: '°C' },
    schemes: [],
  });

  const offersAuthorsEditor = (schemeOnly) => {
    act(() => {
      ReactDOM.render(
        <RepoReactionDetails reaction={reaction(schemeOnly)} isPublished={false} canComment />,
        container,
      );
    });
    return container.textContent.includes('Authors & Reviewers');
  };

  it('offers the Authors & Reviewers editor', () => {
    expect(offersAuthorsEditor(false)).toBe(true);
  });

  it('offers it for a scheme-only reaction too', () => {
    expect(offersAuthorsEditor(true)).toBe(true);
  });
});
