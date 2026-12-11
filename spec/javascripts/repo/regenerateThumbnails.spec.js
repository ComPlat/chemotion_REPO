import expect from 'expect';
import React from 'react';
import ReactDOM from 'react-dom';
import { act } from 'react-dom/test-utils';
import AnalysisRenderer from 'src/repo/chemrepo/analysis/AnalysisRenderer';
import RepoRegenerateThumbnailsBtn, {
  summarizeRegeneration,
} from 'src/repo/chemrepo/common/RepoRegenerateThumbnailsBtn';
import RepoReactionDetails from 'src/repo/repoHome/RepoReactionDetails';
import RepoSample from 'src/repo/repoHome/RepoSample';
import NotificationActions from 'src/stores/alt/actions/NotificationActions';
import { onThumbnailsRefreshed } from 'src/utilities/imageHelper';

// Let the fetch promise chain settle.
const flush = () =>
  new Promise((resolve) => {
    setTimeout(resolve, 0);
  });

describe('summarizeRegeneration', () => {
  it('reports what was rebuilt and what was current', () => {
    expect(summarizeRegeneration({ rebuilt: 2, current: 5 })).toEqual({
      message: '2 regenerated, 5 already up to date.',
      level: 'success',
    });
  });

  it('warns with the reasons for what could not be rebuilt', () => {
    expect(
      summarizeRegeneration({ rebuilt: 1, missing_original: 1, failed: 2 }),
    ).toEqual({
      message:
        '1 regenerated, 3 could not be regenerated (original file missing: 1, conversion failed: 2).',
      level: 'warning',
    });
  });

  it('says so when there is nothing to rebuild', () => {
    expect(summarizeRegeneration({}).message).toBe(
      'No dataset images with a thumbnail found.',
    );
  });
});

describe('RepoRegenerateThumbnailsBtn', () => {
  const originalFetch = global.fetch;
  const originalAdd = NotificationActions.add;
  const originalNow = Date.now;
  let container;
  let requests;
  let notices;
  let refreshed;
  let stopListening;

  const answer = (json) => {
    global.fetch = (url, options) => {
      requests.push({ url, body: JSON.parse(options.body) });
      return Promise.resolve({ json: () => Promise.resolve(json) });
    };
  };

  // An HTML error page, as a proxy answers.
  const answerPage = (status, statusText) => {
    global.fetch = () =>
      Promise.resolve({
        status,
        statusText,
        json: () => Promise.reject(new SyntaxError("Unexpected token '<'")),
      });
  };

  // No answer at all, as when the connection fails, after waiting this long.
  const failAfter = (waitedMs) => {
    let now = originalNow();
    Date.now = () => now;
    global.fetch = () => {
      now += waitedMs;
      return Promise.reject(new TypeError('Failed to fetch'));
    };
  };

  const click = async () => {
    act(() => {
      ReactDOM.render(
        <RepoRegenerateThumbnailsBtn
          elementType="Container"
          elementId={42}
          compact
        />,
        container,
      );
    });
    await act(async () => {
      container
        .querySelector('button')
        .dispatchEvent(new MouseEvent('click', { bubbles: true }));
      await flush();
    });
  };

  beforeEach(() => {
    container = document.createElement('div');
    requests = [];
    notices = [];
    refreshed = [];
    NotificationActions.add = (notice) => notices.push(notice);
    stopListening = onThumbnailsRefreshed((ids) => refreshed.push(ids));
  });

  afterEach(() => {
    ReactDOM.unmountComponentAtNode(container);
    stopListening();
    global.fetch = originalFetch;
    NotificationActions.add = originalAdd;
    Date.now = originalNow;
  });

  it('rebuilds the element and reloads the rebuilt thumbnails in place', async () => {
    answer({ counts: { rebuilt: 1, current: 1 }, rebuilt_ids: [7] });

    await click();

    expect(requests).toEqual([
      {
        url: '/api/v1/repository/thumbnails/regenerate',
        body: { type: 'Container', id: 42 },
      },
    ]);
    expect(refreshed).toEqual([[7]]);
    expect(notices.map((n) => n.message)).toEqual([
      '1 regenerated, 1 already up to date.',
    ]);
    expect(container.querySelector('button').disabled).toBe(false);
  });

  it('shows the refusal of the API', async () => {
    answer({ error: '401 Unauthorized' });

    await click();

    expect(refreshed).toEqual([]);
    expect(notices).toEqual([expect.objectContaining({ level: 'error' })]);
    expect(notices[0].message).toContain('401 Unauthorized');
  });

  // The server goes on rebuilding after the proxy gave up waiting.
  it('says a rebuild that timed out may still be running', async () => {
    answerPage(504, 'Gateway Time-out');

    await click();

    expect(refreshed).toEqual([]);
    expect(notices).toEqual([
      expect.objectContaining({
        level: 'warning',
        message:
          'No answer in time (504 Gateway Time-out); the thumbnails may still be rebuilding. ' +
          'Reload the page in a minute to see them.',
      }),
    ]);
    expect(container.querySelector('button').disabled).toBe(false);
  });

  // A connection dropped while waiting leaves the server rebuilding as well.
  it('says the same when the connection dropped after a wait', async () => {
    failAfter(60000);

    await click();

    expect(notices).toEqual([
      expect.objectContaining({
        level: 'warning',
        message:
          'No answer in time (Failed to fetch); the thumbnails may still be rebuilding. ' +
          'Reload the page in a minute to see them.',
      }),
    ]);
  });

  // Offline, or the server refused the connection: nothing was started.
  it('says it failed when the request failed at once', async () => {
    failAfter(0);

    await click();

    expect(notices).toEqual([
      expect.objectContaining({
        level: 'error',
        message: 'Could not regenerate the thumbnails: Failed to fetch',
      }),
    ]);
  });

  it('shows the status of any other answer that is not JSON', async () => {
    answerPage(500, 'Internal Server Error');

    await click();

    expect(notices).toEqual([
      expect.objectContaining({
        level: 'error',
        message:
          'Could not regenerate the thumbnails: 500 Internal Server Error',
      }),
    ]);
  });
});

describe('AnalysisRenderer thumbnail button', () => {
  const analysis = {
    id: 7,
    extended_metadata: {
      kind: 'CHMO:0000593 | 1H NMR',
      content: { ops: [{ insert: '' }] },
    },
    children: [],
  };

  const renderHtml = ({ isReviewer, isPublic }) => {
    const container = document.createElement('div');
    act(() => {
      ReactDOM.render(
        <AnalysisRenderer
          analysis={analysis}
          type="Container"
          isReviewer={isReviewer}
          isPublic={isPublic}
        />,
        container,
      );
    });
    const html = container.innerHTML;
    ReactDOM.unmountComponentAtNode(container);
    return html;
  };

  it('is there for a reviewer on the review page', () => {
    expect(renderHtml({ isReviewer: true, isPublic: false })).toContain(
      'fa-picture-o',
    );
  });

  it('is there for a reviewer on a published page', () => {
    expect(renderHtml({ isReviewer: true, isPublic: true })).toContain(
      'fa-picture-o',
    );
  });

  it('is not there for anyone else', () => {
    expect(renderHtml({ isReviewer: false, isPublic: false })).not.toContain(
      'fa-picture-o',
    );
  });
});

describe('thumbnail buttons of the detail pages', () => {
  const originalFetch = global.fetch;
  const originalGetContext = window.HTMLCanvasElement.prototype.getContext;

  // The QR code draws on a canvas, which jsdom lacks, and the pages fetch images on mount.
  beforeEach(() => {
    global.fetch = () => new Promise(() => {});
    window.HTMLCanvasElement.prototype.getContext = () => null;
  });

  afterEach(() => {
    global.fetch = originalFetch;
    window.HTMLCanvasElement.prototype.getContext = originalGetContext;
  });

  const buttonCount = (element) => {
    const container = document.createElement('div');
    act(() => {
      ReactDOM.render(element, container);
    });
    const count = container.querySelectorAll('.fa-picture-o').length;
    ReactDOM.unmountComponentAtNode(container);
    return count;
  };

  const analysesOf = (...analyses) => ({
    children: [{ container_type: 'analyses', children: analyses }],
  });
  const analysis = (id) => ({
    id,
    container_type: 'analysis',
    extended_metadata: { kind: 'CHMO:0000593 | 1H NMR', content: { ops: [{ insert: '' }] } },
    children: [],
  });

  describe('RepoReactionDetails', () => {
    const reaction = (isReviewer) => ({
      id: 5,
      isReviewer,
      isLogin: true,
      infos: {},
      publication: { id: 9, state: 'completed', taggable_data: { author_ids: [1] } },
      container: analysesOf(),
      products: [{ id: 21, container: analysesOf(analysis(31)) }],
      starting_materials: [],
      reactants: [],
      solvents: [],
      temperature: { userText: '', valueUnit: '°C' },
      schemes: [],
    });

    it('has one for the reaction, its product and the analysis, for a reviewer on the published page', () => {
      expect(buttonCount(<RepoReactionDetails reaction={reaction(true)} isPublished />)).toBe(3);
    });

    // There the reaction's own button is in the review button bar.
    it('has none for the reaction itself under review', () => {
      expect(buttonCount(<RepoReactionDetails reaction={reaction(true)} isPublished={false} />)).toBe(2);
    });

    it('has none for anyone else', () => {
      expect(buttonCount(<RepoReactionDetails reaction={reaction(false)} isPublished />)).toBe(0);
    });
  });

  describe('RepoSample', () => {
    const sample = {
      id: 11,
      molecule_id: 3,
      showed_name: 'Sample',
      container: analysesOf(),
      author_ids: [1],
      reaction_ids: [],
      versions: [],
      labels: [],
      components: [],
      segments: [],
    };
    const renderSample = ({ isPublished, isReviewer }) => (
      <RepoSample
        sample={sample}
        pubData={{ id: 9 }}
        tagData={{}}
        element={{ molecule: {} }}
        isPublished={isPublished}
        isReviewer={isReviewer}
      />
    );

    it('has one for a reviewer on the published page', () => {
      expect(buttonCount(renderSample({ isPublished: true, isReviewer: true }))).toBe(1);
    });

    // There it is in the review button bar of RepoSampleDetails.
    it('has none under review', () => {
      expect(buttonCount(renderSample({ isPublished: false, isReviewer: true }))).toBe(0);
    });

    it('has none for anyone else', () => {
      expect(buttonCount(renderSample({ isPublished: true, isReviewer: false }))).toBe(0);
    });
  });
});
