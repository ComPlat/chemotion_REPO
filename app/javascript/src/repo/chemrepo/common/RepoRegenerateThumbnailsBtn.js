import React, { useState } from 'react';
import PropTypes from 'prop-types';
import { Button, OverlayTrigger, Spinner, Tooltip } from 'react-bootstrap';
import RepositoryFetcher from 'src/repo/fetchers/RepositoryFetcher';
import NotificationActions from 'src/stores/alt/actions/NotificationActions';
import { refreshThumbnails } from 'src/utilities/imageHelper';

// What the button covers: the element and everything published under it.
const SCOPE = {
  Reaction: 'this reaction, its products and all their analyses',
  Sample: 'this sample and all its analyses',
  Container: 'this analysis',
};

// The actions of ThumbnailRegeneration.regenerate_attachments that leave a thumbnail as it was.
const PROBLEMS = {
  failed: 'conversion failed',
  missing_original: 'original file missing',
  unsupported: 'file type not supported',
  no_thumbnail: 'thumbnail file missing',
  error: 'error',
};

const NOTICE_TITLE = 'Dataset thumbnails';

// What a proxy answers when it gives up waiting; the server goes on rebuilding a large tree.
const GATEWAY_TIMEOUTS = [502, 504];

// A connection dropped after this long with no answer (status 0) may leave the server rebuilding as
// well. One that failed sooner was refused or never sent, and started nothing; proxies wait longer.
const DROPPED_AFTER_MS = 10000;

const mayStillRun = (error, waitedMs) =>
  GATEWAY_TIMEOUTS.includes(error.status) ||
  (error.status === 0 && waitedMs >= DROPPED_AFTER_MS);

const failureNotice = (error, waitedMs) =>
  mayStillRun(error, waitedMs)
    ? {
        message:
          `No answer in time (${error.message}); the thumbnails may still be rebuilding. ` +
          'Reload the page in a minute to see them.',
        level: 'warning',
      }
    : {
        message: `Could not regenerate the thumbnails: ${error.message}`,
        level: 'error',
      };

/**
 * Turns the counts the API answers with into a notification message and level.
 *
 * @param {Object<string, number>} counts - Attachments per action, e.g. { rebuilt: 2, current: 5 }.
 * @returns {{ message: string, level: string }}
 */
export const summarizeRegeneration = (counts = {}) => {
  const { rebuilt = 0, current = 0, ...rest } = counts;
  const problems = Object.entries(rest).filter(([, count]) => count > 0);
  const failed = problems.reduce((sum, [, count]) => sum + count, 0);
  const parts = [];
  if (rebuilt) parts.push(`${rebuilt} regenerated`);
  if (current) parts.push(`${current} already up to date`);
  if (failed) {
    const reasons = problems
      .map(([action, count]) => `${PROBLEMS[action] || action}: ${count}`)
      .join(', ');
    parts.push(`${failed} could not be regenerated (${reasons})`);
  }
  return {
    message:
      parts.length > 0
        ? `${parts.join(', ')}.`
        : 'No dataset images with a thumbnail found.',
    level: failed ? 'warning' : 'success',
  };
};

const notify = ({ message, level }) =>
  NotificationActions.add({
    title: NOTICE_TITLE,
    message,
    level,
    position: 'tc',
    autoDismiss: 10,
  });

/**
 * Lets a reviewer rebuild the blurred dataset thumbnails (made before they went from 128 to 800 px)
 * of a reaction, a sample or an analysis, under review or published. The rebuilt ones load again
 * in place.
 */
function RepoRegenerateThumbnailsBtn({ elementType, elementId, compact }) {
  const [busy, setBusy] = useState(false);

  const regenerate = () => {
    setBusy(true);
    const sentAt = Date.now();
    RepositoryFetcher.regenerateThumbnails(elementType, elementId)
      .then((json) => {
        if (json.error) throw new Error(json.error);
        setBusy(false);
        notify(summarizeRegeneration(json.counts));
        refreshThumbnails(json.rebuilt_ids);
      })
      .catch((error) => {
        setBusy(false);
        notify(failureNotice(error, Date.now() - sentAt));
      });
  };

  const icon = busy ? (
    <Spinner animation="border" size="sm" />
  ) : (
    <i className="fa fa-picture-o" />
  );
  const button = compact ? (
    <Button
      size="sm"
      variant="outline-dark"
      className="rounded-circle p-0 m-1"
      style={{
        width: '20px',
        height: '20px',
        lineHeight: '18px',
        fontSize: '10px',
      }}
      onClick={regenerate}
      disabled={busy}
    >
      {icon}
    </Button>
  ) : (
    <Button
      variant="outline-dark"
      size="xsm"
      onClick={regenerate}
      disabled={busy}
    >
      {icon}
      &nbsp;Thumbnails
    </Button>
  );

  return (
    <OverlayTrigger
      placement="top"
      overlay={
        <Tooltip id={`regenerate-thumbnails-${elementType}-${elementId}`}>
          {`Regenerate the blurred dataset thumbnails of ${SCOPE[elementType]} (reviewers only)`}
        </Tooltip>
      }
    >
      {/* A disabled button fires no mouse events, so the tooltip hangs on a wrapper. */}
      <span className="d-inline-block">{button}</span>
    </OverlayTrigger>
  );
}

RepoRegenerateThumbnailsBtn.propTypes = {
  elementType: PropTypes.oneOf(['Reaction', 'Sample', 'Container']).isRequired,
  elementId: PropTypes.number.isRequired,
  // A small round icon button, for the headers of a product or an analysis.
  compact: PropTypes.bool,
};

RepoRegenerateThumbnailsBtn.defaultProps = {
  compact: false,
};

export default RepoRegenerateThumbnailsBtn;
