// Carries a one-shot search seed across the Aviator route change from the
// welcome page to the publications page. PublicationSearchPage consumes it
// once on mount, so navigating away and back does not re-apply stale params.
let seed = null;

export const setPublicationSearchSeed = (next) => {
  seed = next || null;
};

export const consumePublicationSearchSeed = () => {
  const current = seed;
  seed = null;
  return current;
};

// Data-type value for Sample publications with a physical sample in the
// Molecule Archive (RepoSearchFacetHelpers::MOLECULE_ARCHIVE on the server).
export const MOLECULE_ARCHIVE_TYPE = 'MoleculeArchive';

// The Molecule Archive has no page of its own: its entry points open the
// publication search with this data type ticked.
export const seedMoleculeArchiveSearch = () => {
  setPublicationSearchSeed({
    filters: { elementTypes: [MOLECULE_ARCHIVE_TYPE] },
  });
};
