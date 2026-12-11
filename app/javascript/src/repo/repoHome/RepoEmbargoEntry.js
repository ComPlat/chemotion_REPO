import React from 'react';
import PropTypes from 'prop-types';
import {
  Badge,
  Button,
  OverlayTrigger,
  Popover,
  Tooltip,
} from 'react-bootstrap';
import RepoConst from 'src/repo/chemrepo/common/RepoConst';
import StateLabel from 'src/repo/chemrepo/common/StateLabel';
import RepoSvgZoomModal from 'src/repo/chemrepo/common/RepoSvgZoomModal';
import SVGView, { structureSvgPath } from 'src/repo/chemrepo/SVGViewPan';
import { getFormattedISODateTime } from 'src/repo/chemrepo/date-utils';

// Authors listed before the rest collapse into "… +N more", as on the
// publication list.
const MAX_AUTHORS = 6;

// One entry of an embargo bundle, laid out like a publication search result
// (publicationSearch/ResultsList) and styled by the same rules: a large
// structure thumbnail with a hover preview and a zoom button, and beside it a
// badges row plus the submission details. With an entry open in the detail
// pane the list is narrow, so the thumbnail spans the row and the text goes
// underneath it.
function RepoEmbargoEntry({
  element,
  onClick,
  user,
  isOwner,
  currentElement,
  onMoveClick,
}) {
  const isReaction = element.type === 'Reaction';
  const openElement = isReaction
    ? currentElement?.reaction
    : currentElement?.sample;
  const detailOpen = !!currentElement;
  const isSelected = openElement?.id === element.id;
  const canMove = user === null || isOwner;
  const isAnonymous = user?.type === RepoConst.U_TYPE.ANONYMOUS;
  const svgPath = structureSvgPath(element.svg, element.type);
  const submittedAt = getFormattedISODateTime(element.submit_at);
  const authors = element.authors || [];
  const authorsText =
    authors.slice(0, MAX_AUTHORS).join('; ') +
    (authors.length > MAX_AUTHORS
      ? `; … +${authors.length - MAX_AUTHORS} more`
      : '');

  const open = () => onClick(element.type.toLowerCase(), element.id);
  // Keys pressed on the move or zoom button (or inside the zoom modal, which
  // React bubbles through its portal) belong to them, not to the row.
  // Keyboard and screen-reader users open the entry through this button,
  // shown while focused; the row stays a plain container, since a row acting
  // as a button may not hold the zoom button inside it.
  const openButton = (
    <button
      type="button"
      className="visually-hidden-focusable repo-search-result-open"
      onClick={(ev) => {
        ev.stopPropagation();
        open();
      }}
      aria-current={isSelected ? 'true' : undefined}
    >
      {`Open ${element.type} ${element.title || ''}`.trim()}
    </button>
  );

  const moveButton = canMove && (
    <OverlayTrigger
      placement="bottom"
      overlay={
        <Tooltip id="moveEmbargo">Move to another embargoed bundle</Tooltip>
      }
    >
      <Button
        size="sm"
        variant="light"
        className="embargo-entry-move align-self-center"
        onClick={(ev) => {
          ev.stopPropagation();
          onMoveClick(element);
        }}
      >
        <i className="fa fa-exchange" aria-hidden="true" />
        <span className="visually-hidden">
          Move to another embargoed bundle
        </span>
      </Button>
    </OverlayTrigger>
  );

  const badgesRow = (
    <div className="d-flex align-items-baseline gap-1 flex-wrap mb-1">
      <Badge
        bg={isReaction ? 'info' : 'success'}
        className="repo-result-element-badge"
        title={element.type}
      >
        <i
          className={`icon-${element.type.toLowerCase()}`}
          aria-hidden="true"
        />
        <span className="visually-hidden">{element.type}</span>
      </Badge>
      <span className="badge bg-light text-dark border">{element.title}</span>
      {element.scheme_only === true && (
        <Badge bg="secondary">Scheme only</Badge>
      )}
      {!isAnonymous && StateLabel(element.state)}
      {element.ana_cnt > 0 && (
        <span className="repo-result-meta" title="Number of analyses">
          {element.ana_cnt} analyses
        </span>
      )}
      {moveButton}
    </div>
  );

  // Hover preview of the full-size structure/scheme, as on the publication
  // list. Its arrow is hidden via .repo-search-thumb-popover.
  const thumbPopover = svgPath && (
    <Popover
      id={`repo-embargo-thumb-pop-${element.type}-${element.id}`}
      className="repo-search-thumb-popover"
      style={{ maxWidth: 'none', maxHeight: 'none' }}
    >
      <div style={{ padding: 8 }}>
        <img
          src={svgPath}
          alt=""
          style={{
            display: 'block',
            maxWidth: '55vw',
            maxHeight: '45vh',
            width: 'auto',
            height: 'auto',
          }}
        />
      </div>
    </Popover>
  );

  const authorsLine = authors.length > 0 && (
    <div
      className={`repo-result-meta${detailOpen ? ' repo-result-meta-clip' : ''}`}
      title={detailOpen ? authorsText : undefined}
    >
      <strong>Authors: </strong>
      {authorsText}
    </div>
  );

  const structure = (
    <SVGView
      svg={element.svg}
      type={element.type}
      className="embargo-entry-svg"
    />
  );

  const rowClassName = [
    'repo-search-result-row',
    'cursor-pointer',
    detailOpen && 'is-detail-open',
    isSelected && 'is-selected',
  ]
    .filter(Boolean)
    .join(' ');

  return (
    <li>
      {/* The row click is a mouse shortcut for the open button. */}
      {/* eslint-disable-next-line jsx-a11y/click-events-have-key-events, jsx-a11y/no-static-element-interactions */}
      <div className={rowClassName} onClick={open}>
        {openButton}
        <div className="repo-search-result-row-top d-flex gap-3">
          <div className="repo-search-result-thumb flex-shrink-0">
            {svgPath ? (
              <>
                <OverlayTrigger
                  trigger={['hover', 'focus']}
                  placement="right"
                  overlay={thumbPopover}
                >
                  <div className="embargo-entry-svg-wrap">{structure}</div>
                </OverlayTrigger>
                <RepoSvgZoomModal
                  svgPath={svgPath}
                  title={element.title || element.type}
                  buttonClassName="repo-search-result-thumb-zoom"
                />
              </>
            ) : (
              structure
            )}
          </div>
          {!detailOpen && (
            <div className="repo-search-result-meta-col flex-grow-1 min-w-0">
              {badgesRow}
              <div className="repo-result-meta">
                <strong>Contributor: </strong>
                {element.published_by}
              </div>
              <div className="repo-result-meta">
                <strong>Submitted on: </strong>
                {submittedAt}
              </div>
              {authorsLine}
            </div>
          )}
        </div>
        {detailOpen && (
          <div className="repo-search-result-row-bottom">
            {badgesRow}
            <div
              className="repo-result-meta repo-result-meta-clip"
              title={`${element.published_by} · ${submittedAt}`}
            >
              {element.published_by}
              <span className="embargo-entry-dot">&middot;</span>
              {submittedAt}
            </div>
            {authorsLine}
          </div>
        )}
      </div>
    </li>
  );
}

RepoEmbargoEntry.propTypes = {
  element: PropTypes.shape({
    id: PropTypes.number.isRequired,
    type: PropTypes.string.isRequired,
    title: PropTypes.string,
    svg: PropTypes.string,
    state: PropTypes.string,
    published_by: PropTypes.string,
    submit_at: PropTypes.string,
    scheme_only: PropTypes.bool,
    ana_cnt: PropTypes.number,
    authors: PropTypes.arrayOf(PropTypes.string),
  }).isRequired,
  onClick: PropTypes.func.isRequired,
  onMoveClick: PropTypes.func.isRequired,
  user: PropTypes.shape({ type: PropTypes.string }),
  isOwner: PropTypes.bool,
  currentElement: PropTypes.shape({
    sample: PropTypes.shape({ id: PropTypes.number }),
    reaction: PropTypes.shape({ id: PropTypes.number }),
  }),
};

RepoEmbargoEntry.defaultProps = {
  user: null,
  isOwner: false,
  currentElement: null,
};

export default RepoEmbargoEntry;
