import AttachmentFetcher from 'src/fetchers/AttachmentFetcher';
import createThumbnailLoader from 'src/utilities/thumbnailLoader';
import moment from 'moment';

// Shared across every caller, so the same attachment is fetched at most once
// per session and a whole detail page costs one bulk request instead of one
// request per analysis.
const loadThumbnailSrc = createThumbnailLoader({
  fetchOne: id => AttachmentFetcher.fetchThumbnail({ id }),
  fetchMany: ids => AttachmentFetcher.fetchThumbnails(ids),
});

const parseDateWithMoment = (dateStr) => moment(dateStr, 'DD.MM.YYYY, HH:mm:ss Z');

const previewContainerImage = (
  container,
  noAttSvg = '/images/wild_card/no_attachment.svg',
  noAvaSvg = '/images/wild_card/not_available.svg'
) => {
  const rawImg = (container.preview_img || {}).preview;
  switch (rawImg) {
    case null:
    case undefined:
      return noAttSvg;
    case 'not available':
      return noAvaSvg;
    default:
      return `data:image/png;base64,${rawImg}`;
  }
};

// The formatted updated_at is truncated to whole seconds, so it cannot separate
// two images written milliseconds apart - which is how a re-processed spectrum
// differs from the original it was derived from. updated_at_micros carries the
// full stored precision; the formatted value is the fallback for a payload that
// predates it.
const updatedAtOf = (att) => (
  Number.isFinite(att.updated_at_micros)
    ? att.updated_at_micros
    : parseDateWithMoment(att.updated_at).valueOf() * 1000
);

// A tie survives even at full precision when one statement stamps several rows,
// so end on the id rather than letting array order decide - that order is
// whatever Postgres returns for an association with no ORDER BY, and it shifts
// whenever a row is rewritten. The subtraction yielding NaN for an unparseable
// date lands here too.
const newestFirst = (a, b) => updatedAtOf(b) - updatedAtOf(a) || b.id - a.id;

/**
 * Extracts the most relevant attachment (combined or latest) from a container's dataset children.
 *
 * This function searches through all child containers of type 'dataset', collects their attachments,
 * filters those that have a thumbnail (`thumb`), and then returns the following in priority:
 * - The attachment whose filename includes the word "combined" (case-insensitive).
 * - Otherwise, the most recently updated attachment.
 * - If none are found, returns `null`.
 *
 * @param {Object} container - The container object containing potential children.
 * @param {Array<Object>} container.children - An array of child container objects.
 * @returns {Object|null} The selected attachment object with a thumbnail, or `null` if none are found.
 */
const getAttachmentFromContainer = (container) => {
  const datasetChildren = container.children?.filter((child) => child.container_type === 'dataset') || [];
  const attachments = datasetChildren
    .flatMap((child) => child.attachments || [])
    .filter((att) => att.thumb);
  const combinedImageAttachment = attachments
    .filter((att) => att.filename?.toLowerCase().includes('combined'))
    .sort(newestFirst)[0];
  const latestImageAttachment = [...attachments].sort(newestFirst)[0];
  return combinedImageAttachment || latestImageAttachment || null;
};

// Whether any dataset of the container still holds a file, with or without a
// thumbnail: tells "no preview image" apart from "no attachment".
const containerHasFiles = (container) => (container?.children || [])
  .filter((child) => child.container_type === 'dataset')
  .some((child) => (child.attachments || []).some((att) => !att.is_deleted));

/**
 * Fetches the base64 thumbnail image source for a given attachment ID.
 *
 * If no ID is provided, or if the fetch fails, a fallback SVG image path is returned.
 *
 * Aim: To retrieve a displayable image source for a given attachment ID by fetching its thumbnail,
 * while gracefully handling missing or invalid IDs and fetch errors using fallback images.
 *
 * Results are cached and coalesced by {@link createThumbnailLoader}: repeated
 * mounts of the same attachment cost nothing, and the ids asked for in one tick
 * go out as a single bulk request.
 *
 * @async
 * @function fetchImageSrcByAttachmentId
 * @param {string|number} id - The ID of the attachment.
 * @param {string} [updatedAt] - The attachment's updated_at, used to invalidate
 *   the cache when a thumbnail is regenerated under the same id.
 * @returns {Promise<string>} A promise that resolves to a base64 image source string or a fallback SVG path.
 */
const fetchImageSrcByAttachmentId = async (id, updatedAt) => {
  if (!id) {
    return '/images/wild_card/no_attachment.svg';
  }
  return loadThumbnailSrc(id, updatedAt);
};

const refreshListeners = new Set();

/**
 * Makes the thumbnails of these attachments load again: from the cache, and in
 * every mounted ImageModal that shows one of them. For thumbnails rebuilt on the
 * server, which keep their attachment's id and updated_at.
 *
 * @param {Array<number>} ids - The ids of the attachments.
 */
const refreshThumbnails = (ids) => {
  if (!ids?.length) return;
  loadThumbnailSrc.forget(ids);
  refreshListeners.forEach((listener) => listener(ids));
};

/**
 * Calls the listener with the attachment ids passed to {@link refreshThumbnails}.
 *
 * @param {(ids: Array<number>) => void} listener
 * @returns {() => void} Stops calling it.
 */
const onThumbnailsRefreshed = (listener) => {
  refreshListeners.add(listener);
  return () => refreshListeners.delete(listener);
};

const previewAttachmentImage = (
  attachment,
  noAvaSvg = '/images/wild_card/not_available.svg'
) => {
  if (attachment.thumb) {
    return `/images/thumbnail/${attachment.identifier}`;
  }
  return noAvaSvg;
};

export {
  previewContainerImage, previewAttachmentImage, fetchImageSrcByAttachmentId, getAttachmentFromContainer,
  containerHasFiles,
};
export { refreshThumbnails, onThumbnailsRefreshed };
