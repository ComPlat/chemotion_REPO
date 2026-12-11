import expect from 'expect';

const MODAL_PATH = require.resolve('../../../app/javascript/src/components/common/ImageModal');
const FETCHER_PATH = require.resolve('../../../app/javascript/src/fetchers/AttachmentFetcher');
const USER_STORE_PATH = require.resolve('../../../app/javascript/src/stores/alt/stores/UserStore');
const IMAGE_HELPER_PATH = require.resolve('../../../app/javascript/src/utilities/imageHelper');

// Warm the dependency tree at load time so no single case pays for compiling
// react-bootstrap and the alt stores and trips the default 2s timeout.
const ImageModal = require(MODAL_PATH).default;
const AttachmentFetcher = require(FETCHER_PATH).default;
const UserStore = require(USER_STORE_PATH).default;
const { refreshThumbnails } = require(IMAGE_HELPER_PATH);

const NOT_AVAILABLE = '/images/wild_card/not_available.svg';

// Both fetchers call the bare `fetch` identifier, so it resolves to the global
// at call time and a plain stub is enough.
const stubFetch = (response) => {
  global.fetch = () => Promise.resolve(response);
};

// Let the promise chain inside fetchImage settle before asserting.
const flush = () => new Promise((resolve) => { setTimeout(resolve, 0); });

// jsdom has no object-URL implementation, so stand one in and record what the
// component hands it: the re-typed blob is the whole point of the PDF cases.
let created = [];
let revoked = [];
const stubObjectUrls = () => {
  created = [];
  revoked = [];
  global.URL.createObjectURL = (blob) => {
    created.push(blob);
    return `blob:${created.length}`;
  };
  global.URL.revokeObjectURL = (url) => revoked.push(url);
};

const blobResponse = (type) => ({
  ok: true,
  status: 200,
  blob: () => Promise.resolve(new Blob(['%PDF-1.4'], { type })),
});

const buildModal = (attachment) => {
  const modal = new ImageModal({ attachment, popObject: { title: 'NMR' } });
  const states = [];
  modal.setState = (state) => states.push(state);
  return { modal, states };
};

describe('AttachmentFetcher.fetchImageAttachment', () => {
  const originalFetch = global.fetch;

  afterEach(() => {
    global.fetch = originalFetch;
  });

  it('rejects on an error response rather than resolving with undefined', async () => {
    stubFetch({ ok: false, status: 401 });

    let rejection = null;
    await AttachmentFetcher.fetchImageAttachment({ id: 727338 }).catch((e) => { rejection = e; });

    expect(rejection).not.toBe(null);
    expect(rejection.message).toContain('401');
    // The id has to survive into the message, otherwise a report from
    // production names no attachment to look up.
    expect(rejection.message).toContain('727338');
  });
});

describe('ImageModal.fetchImage', () => {
  const originalFetch = global.fetch;
  const originalGetState = UserStore.getState;

  const originalCreate = global.URL.createObjectURL;
  const originalRevoke = global.URL.revokeObjectURL;

  beforeEach(() => {
    UserStore.getState = () => ({ currentUser: { id: 1 } });
    stubObjectUrls();
  });

  afterEach(() => {
    global.fetch = originalFetch;
    UserStore.getState = originalGetState;
    global.URL.createObjectURL = originalCreate;
    global.URL.revokeObjectURL = originalRevoke;
  });

  it('falls back to the placeholder when the request fails', async () => {
    stubFetch({ ok: false, status: 401 });
    const { modal, states } = buildModal({ id: 727338 });

    modal.fetchImage();
    await flush();

    expect(states).toEqual([{ fetchSrc: NOT_AVAILABLE }]);
  });

  it('falls back to the placeholder when no attachment is given', async () => {
    stubFetch({ ok: true });
    const { modal, states } = buildModal(null);

    modal.fetchImage();
    await flush();

    expect(states).toEqual([{ fetchSrc: NOT_AVAILABLE }]);
  });

  it('falls back to the placeholder when the attachment has no id', async () => {
    stubFetch({ ok: true });
    const { modal, states } = buildModal({ filename: 'orphan.png' });

    modal.fetchImage();
    await flush();

    expect(states).toEqual([{ fetchSrc: NOT_AVAILABLE }]);
  });

  it('renders a PDF the server typed correctly in the iframe branch', async () => {
    stubFetch(blobResponse('application/pdf'));
    const { modal, states } = buildModal({ id: 728748, filename: 'Messdaten.pdf' });

    modal.fetchImage();
    await flush();

    expect(states).toEqual([{ fetchSrc: 'blob:1', isPdf: true }]);
  });

  // The public download endpoint used to hard-code application/octet-stream,
  // which sent every published PDF down the <img> branch and onto the
  // placeholder. Payloads that predate the fix still have to preview.
  it('re-types a generically typed PDF instead of showing the placeholder', async () => {
    stubFetch(blobResponse('application/octet-stream'));
    const { modal, states } = buildModal({ id: 728748, filename: 'Messdaten.pdf' });

    modal.fetchImage();
    await flush();

    expect(states).toEqual([{ fetchSrc: 'blob:2', isPdf: true }]);
    expect(revoked).toEqual(['blob:1']);
    expect(created[1].type).toBe('application/pdf');
  });

  it('leaves a generically typed image on the img branch', async () => {
    stubFetch(blobResponse('application/octet-stream'));
    const { modal, states } = buildModal({ id: 728749, filename: 'spectrum.png' });

    modal.fetchImage();
    await flush();

    expect(states).toEqual([{ fetchSrc: 'blob:1', isPdf: false }]);
    expect(revoked).toEqual([]);
  });
});

describe('ImageModal modal image URL', () => {
  const originalFetch = global.fetch;
  const originalGetState = UserStore.getState;

  const originalCreate = global.URL.createObjectURL;
  const originalRevoke = global.URL.revokeObjectURL;

  beforeEach(() => {
    UserStore.getState = () => ({ currentUser: null });
    stubObjectUrls();
  });

  afterEach(() => {
    global.fetch = originalFetch;
    UserStore.getState = originalGetState;
    global.URL.createObjectURL = originalCreate;
    global.URL.revokeObjectURL = originalRevoke;
  });

  // A reopened modal renders the stored URL right away; revoking it before
  // the download finishes flashed the "not available" placeholder.
  it('keeps the previous URL alive until the new download is in', async () => {
    stubFetch(blobResponse('image/png'));
    const { modal, states } = buildModal({ id: 330106, thumb: true, filename: 'spectrum.png' });
    modal.state.fetchSrc = 'blob:old';

    modal.fetchImage();
    expect(revoked).toEqual([]);
    await flush();

    expect(states).toEqual([{ fetchSrc: 'blob:1', isPdf: false }]);
    expect(revoked).toEqual(['blob:old']);
  });

  it('revokes the modal URL on unmount', () => {
    const { modal } = buildModal({ id: 330106, thumb: true, filename: 'spectrum.png' });
    modal.state.fetchSrc = 'blob:open';

    modal.componentWillUnmount();

    expect(revoked).toEqual(['blob:open']);
  });

  // A saved annotation keeps the id but bumps updated_at, and the thumbnail
  // then shows the annotated version.
  it('reloads the thumbnail when the attachment is saved again', () => {
    const attachment = (updatedAt) => ({
      id: 330106, thumb: true, filename: 'spectrum.png', updated_at: updatedAt,
    });
    const { modal } = buildModal(attachment('2026-11-04T10:00:00Z'));
    let fetches = 0;
    modal.fetchImageThumbnail = () => { fetches += 1; };
    const prevProps = { attachment: modal.props.attachment };
    modal.props = { ...modal.props, attachment: attachment('2026-11-04T10:05:00Z') };

    modal.componentDidUpdate(prevProps);

    expect(fetches).toBe(1);
  });

  // A thumbnail rebuilt on the server keeps both the id and updated_at.
  it('reloads the thumbnail when it is rebuilt, until unmounted', () => {
    const { modal } = buildModal({ id: 330107, thumb: true, filename: 'spectrum.png' });
    let fetches = 0;
    modal.fetchImageThumbnail = () => { fetches += 1; };

    modal.componentDidMount();
    refreshThumbnails([330106]);
    refreshThumbnails([330107]);
    modal.componentWillUnmount();
    refreshThumbnails([330107]);

    expect(fetches).toBe(2);
  });

  it('reloads a rebuilt thumbnail whose attachment id is a string', () => {
    const { modal } = buildModal({ id: '330109', thumb: true, filename: 'spectrum.png' });
    let fetches = 0;
    modal.fetchImageThumbnail = () => { fetches += 1; };

    modal.componentDidMount();
    refreshThumbnails([330109]);
    modal.componentWillUnmount();

    // Once on mount, once for the rebuild.
    expect(fetches).toBe(2);
  });
});

// A file without a thumbnail used to show "no attachment", which read as if
// the file were missing.
describe('ImageModal.fetchImageThumbnail without a thumbnail', () => {
  const decode = (src) => decodeURIComponent(src.replace(/^data:image\/svg\+xml;charset=utf-8,/, ''));

  it('shows a no-preview placeholder naming the file type', async () => {
    const { modal, states } = buildModal({ id: 330108, thumb: false, filename: 'KT-228_HSQC.jdx' });

    await modal.fetchImageThumbnail();

    expect(states[0].isPlaceholder).toBe(true);
    expect(decode(states[0].thumbnail)).toContain('>JDX</text>');
    expect(decode(states[0].thumbnail)).toContain('no preview');
  });

  it('labels a file without an extension as FILE', async () => {
    const { modal, states } = buildModal({ id: 330109, thumb: false, filename: 'fid' });

    await modal.fetchImageThumbnail();

    expect(decode(states[0].thumbnail)).toContain('>FILE</text>');
  });

  it('says "no preview image" for an analysis whose files have no thumbnail', async () => {
    const modal = new ImageModal({ attachment: null, hasFiles: true, popObject: { title: 'NMR' } });
    const states = [];
    modal.setState = (state) => states.push(state);

    await modal.fetchImageThumbnail();

    expect(states[0].isPlaceholder).toBe(true);
    expect(decode(states[0].thumbnail)).toContain('no preview</tspan><tspan x="50%" dy="1.2em">image');
  });

  it('refreshes the placeholder when the analysis gets its first file', () => {
    const modal = new ImageModal({ attachment: null, hasFiles: true, popObject: { title: 'NMR' } });
    let fetches = 0;
    modal.fetchImageThumbnail = () => { fetches += 1; };

    modal.componentDidUpdate({ attachment: null, hasFiles: false, popObject: { title: 'NMR' } });

    expect(fetches).toBe(1);
  });

  it('keeps "no attachment" when there is no attachment at all', async () => {
    const { modal, states } = buildModal(undefined);

    await modal.fetchImageThumbnail();

    expect(states).toEqual([{ thumbnail: '/images/wild_card/no_attachment.svg', isPlaceholder: true }]);
  });
});

// The image endpoint answers 500 for a file that gets the placeholder, so the
// row must not open a modal that can only show "not available".
describe('ImageModal placeholder row', () => {
  const Enzyme = require('enzyme');
  const Adapter = require('@wojtekmaj/enzyme-adapter-react-17');
  const React = require('react');

  Enzyme.configure({ adapter: new Adapter() });
  const { shallow } = Enzyme;

  const render = (isPlaceholder) => {
    const wrapper = shallow(React.createElement(ImageModal, {
      attachment: { id: 330110, thumb: false, filename: 'KT-228_HSQC.jdx' },
      popObject: { title: 'NMR' },
    }), { disableLifecycleMethods: true });
    wrapper.setState({ thumbnail: 'data:x', isPlaceholder });
    return wrapper.find('.preview-table');
  };

  it('is not clickable', () => {
    const row = render(true);

    expect(row.prop('onClick')).toBe(undefined);
    expect(row.prop('role')).toBe(undefined);
  });

  it('keeps a real thumbnail clickable', () => {
    expect(typeof render(false).prop('onClick')).toBe('function');
  });
});
