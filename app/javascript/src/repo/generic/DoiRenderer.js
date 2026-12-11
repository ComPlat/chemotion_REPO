import React, { useState } from 'react';
import PropTypes from 'prop-types';
import { Button, OverlayTrigger, Tooltip } from 'react-bootstrap';
import LabimotionDoiFetcher from 'src/fetchers/LabimotionDoiFetcher';
import CollaboratorFetcher from 'src/repo/fetchers/CollaboratorFetcher';
import TemplateDoiModal from 'src/repo/generic/TemplateDoiModal';

// Host DOI services. The DOI fetcher and collaborator lookup live in the host;
// currentUser is supplied per cell by the Designer (refSource.currentUser).
const doiFetcher = LabimotionDoiFetcher;
const fetchCollaborations = () => CollaboratorFetcher.fetchMyCollaborations();

// Derives the DOI lifecycle state of a template from its grid row. The host
// exposes `doi_released` once a DOI is minted and `doi_reserved` once a DOI is
// reserved but not yet released; everything else means no DOI exists yet.
const doiStateOf = (data) => {
  if (data?.doi_released) return 'released';
  if (data?.doi_reserved) return 'reserved';
  return 'none';
};

// Per-state icon colour (via Bootstrap text utilities — FontAwesome glyphs use
// `fill="currentColor"`) and tooltip wording: no colour when there is no DOI,
// blue once reserved, green once released.
const DOI_STATE = {
  none: { className: '', label: 'No DOI reserved' },
  reserved: { className: 'text-info', label: 'DOI reserved (not released)' },
  released: { className: 'text-success', label: 'DOI released' },
};

// Renders a single "manage DOI" button per template row, registered as a package
// regComp (`regComp={{ doi: DoiRegCell }}`). The Designer cell passes the klass
// `row`, `genericType`, and `currentUser` (from refSource); the host owns the DOI
// workflow via TemplateDoiModal + doiFetcher. The tag icon is colour-coded by DOI
// state (none = no colour, blue = reserved, green = released).
function DoiRegCell({ row, genericType, currentUser }) {
  const [show, setShow] = useState(false);

  if (!row?.id || !doiFetcher) return null; // unsaved row → no DOI yet

  const { className, label } = DOI_STATE[doiStateOf(row)];
  const type = String(genericType).toLowerCase(); // 'Element' -> 'element'

  return (
    <>
      <OverlayTrigger
        placement="top"
        delay={{ show: 1000, hide: 0 }}
        overlay={
          <Tooltip className="pre_line_tooltip">{`${label} — manage the DOI of this ${type} template`}</Tooltip>
        }
      >
        <Button
          size="sm"
          variant="light"
          className={className}
          onClick={() => setShow(true)}
        >
          DOI
        </Button>
      </OverlayTrigger>
      <TemplateDoiModal
        type={type}
        klass={row}
        currentUser={currentUser}
        show={show}
        onHide={() => setShow(false)}
        fetcher={doiFetcher}
        fetchCollaborations={fetchCollaborations}
      />
    </>
  );
}

DoiRegCell.propTypes = {
  row: PropTypes.shape({
    id: PropTypes.number,
    doi_released: PropTypes.bool,
    doi_reserved: PropTypes.bool,
  }),
  genericType: PropTypes.string.isRequired,
  // eslint-disable-next-line react/forbid-prop-types
  currentUser: PropTypes.object,
};

DoiRegCell.defaultProps = { row: null, currentUser: null };

export default DoiRegCell;
