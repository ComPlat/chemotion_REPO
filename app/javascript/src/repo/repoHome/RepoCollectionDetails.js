import React from 'react';
import PropTypes from 'prop-types';
import { Button, OverlayTrigger, Tooltip } from 'react-bootstrap';
import RepoReactionDetails from 'src/repo/repoHome/RepoReactionDetails';
import RepoSampleDetails from 'src/repo/repoHome/RepoSampleDetails';

// The detail panes ship their own close button, but it dispatches
// PublicActions.close, which only clears the store's currentElement and
// navigates to /publications — neither of which closes the pane on this page,
// because the open element lives in RepoCollection's own state. Suppress it and
// let the page hand its own close handler down instead.
const detailFor = (element) => {
  switch (element?.elementType) {
    case 'reaction':
      return <RepoReactionDetails isPublished canClose={false} reaction={element} />;
    case 'molecule':
      return <RepoSampleDetails isPublished canClose={false} element={element} />;
    default:
      return null;
  }
};

function RepoCollectionDetails({ element, onClose }) {
  const detail = detailFor(element);
  if (!detail) return <span />;

  return (
    <div className="repo-collection-detail">
      <div className="repo-collection-detail-bar">
        <OverlayTrigger placement="left" overlay={<Tooltip id="tt-collection-detail-close">Close</Tooltip>}>
          <Button variant="outline-dark" size="sm" onClick={onClose}>
            <i className="fa fa-times" aria-hidden="true" />
          </Button>
        </OverlayTrigger>
      </div>
      {detail}
    </div>
  );
}

RepoCollectionDetails.propTypes = {
  // eslint-disable-next-line react/forbid-prop-types
  element: PropTypes.object,
  onClose: PropTypes.func.isRequired,
};

RepoCollectionDetails.defaultProps = {
  element: null,
};

export default RepoCollectionDetails;
