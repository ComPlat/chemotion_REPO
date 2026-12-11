import 'whatwg-fetch';

// Repository administrators (ENV REPO_ADMIN) maintaining other users' affiliations.
// Backed by Chemotion::RepoAdminAPI.

const AFFILIATION_FIELDS = [
  'organization',
  'country',
  'department',
  'group',
  'from',
  'to',
];

const request = (url, { method = 'GET', body } = {}) =>
  fetch(url, {
    credentials: 'same-origin',
    method,
    headers: { Accept: 'application/json', 'Content-Type': 'application/json' },
    body: body ? JSON.stringify(body) : undefined,
  }).then(async (response) => {
    if (response.status === 204) return null;
    const json = await response.json().catch(() => null);
    // HTTP/2 has no status text; the status keeps the message from being empty.
    if (!response.ok)
      throw new Error(
        (json && json.error) ||
          response.statusText ||
          `Request failed (${response.status})`,
      );
    return json;
  });

// The editor posts its whole row (id, disabled, created_at, ...); send only what the API declares.
const affiliationBody = (params) =>
  AFFILIATION_FIELDS.reduce(
    (body, field) => ({ ...body, [field]: params[field] ?? '' }),
    {},
  );

export default class RepoAdminFetcher {
  static searchUsers(query) {
    return request(
      `/api/v1/repo_admin/users?query=${encodeURIComponent(query)}`,
    );
  }

  // The data source the Affiliations editor expects, bound to one user. Unless quiet is false,
  // the user is not emailed about the changes saved through it.
  static userAffiliationsFetcher(userId, { quiet = true } = {}) {
    const base = `/api/v1/repo_admin/users/${userId}/affiliations`;
    return {
      getAll: () => request(base),
      create: (params) =>
        request(base, {
          method: 'POST',
          body: { ...affiliationBody(params), quiet },
        }),
      update: (params) =>
        request(`${base}/${params.id}`, {
          method: 'PUT',
          body: { ...affiliationBody(params), quiet },
        }),
      remove: (id) =>
        request(`${base}/${id}?quiet=${quiet}`, { method: 'DELETE' }),
    };
  }
}
