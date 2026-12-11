// Person helpers shared by the template DOI publication editors. Authors and
// the contributor are the same shape — a DataCite personal name plus ORCID and
// affiliation — even though they are edited apart: the contributor need not be
// one of the authors.

const EMPTY_AFFILIATION = { affiliation: '', affiliationId: undefined, rorId: '' };

// `current_affiliations` arrives in two shapes: CollaboratorEntity exposes the
// Affiliation records themselves (so ROR comes along), while UserEntity reduces
// them to an { id: "dept, org, country" } map (so it does not). Both are read
// here, and the most recent one wins; a missing ROR is filled in server-side
// from affiliation_id when the metadata is saved.
export const firstAffiliation = (affiliations) => {
  if (Array.isArray(affiliations)) {
    const aff = affiliations[0];
    if (!aff) return EMPTY_AFFILIATION;
    const parts = [aff.department, aff.organization, aff.country].filter((p) => p && `${p}`.trim());
    return { affiliation: parts.join(', '), affiliationId: aff.id, rorId: aff.ror_id || '' };
  }
  if (affiliations && typeof affiliations === 'object') {
    const [id, text] = Object.entries(affiliations)[0] || [];
    if (!id) return EMPTY_AFFILIATION;
    return { affiliation: `${text || ''}`, affiliationId: Number(id) || id, rorId: '' };
  }
  return EMPTY_AFFILIATION;
};

// Map a collaborator / current-user record onto the editor's person shape.
export const recordToPerson = (user) => {
  const { affiliation, affiliationId, rorId } = firstAffiliation(user.current_affiliations);
  return {
    givenName: user.first_name || '',
    familyName: user.last_name || '',
    orcid: user.orcid || '',
    affiliation,
    affiliation_id: affiliationId,
    ror_id: rorId,
  };
};

export const personName = (person) => [person?.givenName, person?.familyName]
  .filter((part) => part && `${part}`.trim())
  .join(' ');

// ORCID identifies a person when both sides carry one — the same rule the
// backend's normalizer applies; otherwise fall back to the name pair.
export const samePerson = (a, b) => {
  if (!a || !b) return false;
  if (a.orcid && b.orcid) return a.orcid === b.orcid;
  return (a.givenName || '').toLowerCase() === (b.givenName || '').toLowerCase()
    && (a.familyName || '').toLowerCase() === (b.familyName || '').toLowerCase();
};

export const hasName = (person) => personName(person) !== '';

// Moves the entry at `from` to `to`, returning a new list. A move past either
// end returns the list untouched, so callers can hand a click through without
// checking the bounds themselves.
export const moveItem = (list, from, to) => {
  if (to < 0 || to >= list.length || from === to) return list;
  const next = [...list];
  const [item] = next.splice(from, 1);
  next.splice(to, 0, item);
  return next;
};
