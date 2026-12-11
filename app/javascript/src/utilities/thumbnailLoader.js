const NOT_AVAILABLE = '/images/wild_card/not_available.svg';

const toSrc = base64 => (base64 ? `data:image/png;base64,${base64}` : NOT_AVAILABLE);

/**
 * Builds a cached, request-coalescing thumbnail loader.
 *
 * Every ImageModal fetches its thumbnail on mount, and an element detail mounts
 * one per analysis — a published reaction plus its products routinely mounts a
 * dozen, all of them even while the panel is collapsed, since Collapse keeps its
 * children mounted. Without this layer that is one HTTP request each, repeated
 * in full every time the detail remounts.
 *
 * `fetchOne(id)` must resolve to a base64 string. `fetchMany(ids)` is optional;
 * when given, the ids requested within the same tick go out as a single bulk
 * request, and only the ids the bulk response omits fall back to `fetchOne`.
 *
 * Entries are keyed by attachment id *and* a version (its `updated_at`), so an
 * attachment whose thumbnail is regenerated in place — image annotation reuses
 * the id — is refetched instead of served stale.
 *
 * @param {Object} fetchers
 * @param {(id: number) => Promise<string>} fetchers.fetchOne
 * @param {(ids: number[]) => Promise<Object>} [fetchers.fetchMany]
 * @returns {(id: number, version?: string) => Promise<string>} loader
 */
const createThumbnailLoader = ({ fetchOne, fetchMany }) => {
  const cache = new Map();
  let queue = [];
  let scheduled = false;

  const loadOne = id =>
    Promise.resolve()
      .then(() => fetchOne(id))
      .then(toSrc)
      .catch(() => NOT_AVAILABLE);

  const flush = () => {
    const batch = queue;
    queue = [];
    scheduled = false;

    Promise.resolve()
      .then(() => fetchMany(batch.map(entry => entry.id)))
      .catch(() => null)
      .then(json => {
        const byId = new Map(
          (json?.thumbnails || [])
            .filter(t => t && t.id != null)
            .map(t => [t.id, t.thumbnail])
        );
        // An id missing from the bulk response — permission-filtered, or the
        // whole request failed — must not blank that thumbnail: ask for it on
        // its own, exactly as it worked before this layer existed.
        batch.forEach(({ id, resolve }) => {
          if (byId.has(id)) resolve(toSrc(byId.get(id)));
          else resolve(loadOne(id));
        });
      });
  };

  const enqueue = id =>
    new Promise(resolve => {
      queue.push({ id, resolve });
      if (!scheduled) {
        scheduled = true;
        setTimeout(flush, 0);
      }
    });

  const remember = (key, promise) => {
    cache.set(key, promise);
    // Never cache a miss for the rest of the session: a transient error would
    // otherwise pin the placeholder onto that thumbnail until a page reload.
    promise.then(src => {
      if (src === NOT_AVAILABLE) cache.delete(key);
    });
    return promise;
  };

  const load = (id, version) => {
    const key = `${id}@${version || ''}`;
    if (cache.has(key)) return cache.get(key);
    return remember(key, fetchMany ? enqueue(id) : loadOne(id));
  };

  // Drops every cached version of these ids. A thumbnail rebuilt on the server
  // keeps its attachment's id and updated_at, so the key alone cannot tell.
  load.forget = (ids) => {
    const forgotten = new Set(ids.map(String));
    [...cache.keys()]
      .filter((key) => forgotten.has(key.slice(0, key.lastIndexOf('@'))))
      .forEach((key) => cache.delete(key));
  };

  return load;
};

export default createThumbnailLoader;
