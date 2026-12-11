/* eslint-disable react/forbid-prop-types */
import React, { useMemo } from 'react';
import PropTypes from 'prop-types';
import { OverlayTrigger, Tooltip } from 'react-bootstrap';
import { contentToText } from 'src/utilities/quillFormat';
import { instrumentText } from 'src/utilities/ElementUtils';
import { getAttachmentFromContainer } from 'src/utilities/imageHelper';
import { copyToClipboard } from 'src/utilities/clipboard';
import AnalysisDOILink from 'src/repo/chemrepo/analysis/AnalysisDOILink';
import AnalysisIDLink from 'src/repo/chemrepo/analysis/AnalysisIDLink';
import MolViewerListBtn from 'src/components/viewer/MolViewerListBtn';
import Quill2Viewer from 'src/repo/others/Quill2Viewer';
import RepoContainerDatasets from 'src/repo/repoHome/RepoContainerDatasets';
import RepoPreviewImage from 'src/repo/chemrepo/common/RepoPreviewImage';
import RepoPublicComment from 'src/repo/chemrepo/common/RepoPublicComment';
import RepoRegenerateThumbnailsBtn from 'src/repo/chemrepo/common/RepoRegenerateThumbnailsBtn';
import RepoUserComment from 'src/repo/chemrepo/common/RepoUserComment';

// Constants
const TOOLTIP_IDS = {
  DESCRIPTION: '_tip_dataset_description',
  QUILL_VIEWER: '_tip_dataset_quill_viewer',
};

/**
 * Reusable component for clickable content with clipboard functionality
 * @param {Object} props - Component properties
 * @param {string} props.tooltipId - ID for the tooltip
 * @param {Function} props.getClipboardText - Function that returns text to copy
 * @param {React.ReactNode} props.children - Content to display
 * @param {string} props.className - Additional CSS class
 * @param {Object} props.style - Additional inline styles
 * @returns {React.ReactElement} Clickable component
 */
const ClickableClipboardContent = ({
  tooltipId,
  getClipboardText,
  children,
  className = '',
  style = {},
}) => {
  const handleCopy = () => {
    copyToClipboard(getClipboardText());
  };

  const handleKeyDown = e => {
    if (e.key === 'Enter' || e.key === ' ') {
      e.preventDefault();
      copyToClipboard(getClipboardText());
    }
  };

  return (
    <OverlayTrigger
      placement="bottom"
      overlay={<Tooltip id={tooltipId}>copy to clipboard</Tooltip>}
    >
      <div
        className={className}
        tabIndex={0}
        role="button"
        onClick={handleCopy}
        onKeyDown={handleKeyDown}
        style={style}
      >
        {children}
      </div>
    </OverlayTrigger>
  );
};

ClickableClipboardContent.propTypes = {
  tooltipId: PropTypes.string.isRequired,
  getClipboardText: PropTypes.func.isRequired,
  children: PropTypes.node.isRequired,
  className: PropTypes.string,
  style: PropTypes.object,
};

ClickableClipboardContent.defaultProps = {
  className: '',
  style: {},
};

const descriptionSection = val => {
  return !val || val === '' ? null : (
    <div>
      <b style={{ fontSize: '14px' }}>Description</b>
      <div className="desc small-p expand-p">
        <ClickableClipboardContent
          tooltipId={TOOLTIP_IDS.DESCRIPTION}
          getClipboardText={() => val}
          style={{ whiteSpace: 'pre-wrap' }}
        >
          {val}
        </ClickableClipboardContent>
      </div>
    </div>
  );
};

/**
 * Reusable component to render published analysis panel
 * This component displays analysis details including header and datasets
 * @param {Object} props - Component properties
 * @returns {React.ReactElement} AnalysisRenderer component
 */
const AnalysisRenderer = ({
  analysis,
  isPublic,
  userInfo,
  isLogin,
  isReviewer,
  pageId,
  type,
  pageType,
  element,
  hideDoi,
}) => {
  /**
   * Renders the header section of the analysis panel
   * @returns {React.ReactElement} Header section
   */
  const renderHeader = () => {
    const memoizedData = useMemo(() => {
      const content = analysis?.extended_metadata?.content || { ops: [{ insert: '' }] };
      const kind = (analysis.extended_metadata?.kind || '')
        .split('|')
        .pop()
        .trim();
      const attachment = getAttachmentFromContainer(analysis);
      const insText = instrumentText(analysis);
      const anaDescription = analysis?.description || '';

      return { content, kind, attachment, insText, anaDescription };
    }, [analysis]);

    const { content, kind, attachment, insText, anaDescription } = memoizedData;

    // Common props for comment components
    const commentProps = {
      id: analysis.id,
      type,
      pageId,
      pageType,
    };

    // An analysis of a scheme-only reaction keeps its DOI unregistered, so it is not shown.
    const doiLink = hideDoi ? null : <AnalysisDOILink analysis={analysis} isPublic={isPublic} />;
    const crdLink = (
      <AnalysisIDLink
        analysis={analysis}
        isPublic={isPublic}
        insText={insText}
        noLink={hideDoi}
      />
    );

    return (
      <div className="repo-analysis-header">
        <RepoPreviewImage
          key={`preview-${analysis.id}`}
          element={element}
          analysis={analysis}
          isLogin={isLogin}
          isPublic={isPublic}
          attachment={attachment}
          title={kind}
        />
        <div className="abstract">
          <div className="lower-text">
            <div className="sub-title">
              <b>{kind}</b>&nbsp;
              <MolViewerListBtn
                el={element}
                container={analysis}
                isPublic={isPublic}
                disabled={false}
              />
              <RepoPublicComment
                isReviewer={isReviewer}
                id={commentProps.id}
                type={commentProps.type}
                pageId={commentProps.pageId}
                pageType={commentProps.pageType}
                userInfo={userInfo}
                title={kind}
                element={element}
              />
              {isReviewer && (
                <RepoRegenerateThumbnailsBtn
                  compact
                  elementType="Container"
                  elementId={analysis.id}
                />
              )}
              &nbsp;
              <RepoUserComment
                isLogin={isLogin}
                id={commentProps.id}
                type={commentProps.type}
                pageId={commentProps.pageId}
                pageType={commentProps.pageType}
                isPublished={isPublic}
              />
            </div>
            {doiLink}
            {crdLink}
          </div>
          {contentToText(content).trim() && (
            <div className="desc small-p expand-p">
              <ClickableClipboardContent
                tooltipId={TOOLTIP_IDS.QUILL_VIEWER}
                getClipboardText={() => contentToText(content)}
                className="repo-quill-viewer"
              >
                <Quill2Viewer value={content} />
              </ClickableClipboardContent>
            </div>
          )}
          {descriptionSection(anaDescription)}
        </div>
      </div>
    );
  };

  return (
    <div style={{ display: 'flex', flexDirection: 'column' }}>
      {renderHeader()}
      <div>
        <b>Datasets</b>
        <RepoContainerDatasets
          container={analysis}
          element={element}
          isPublic={isPublic}
        />
      </div>
    </div>
  );
};

AnalysisRenderer.propTypes = {
  analysis: PropTypes.object.isRequired,
  type: PropTypes.string.isRequired,
  userInfo: PropTypes.string,
  isPublic: PropTypes.bool,
  isLogin: PropTypes.bool,
  isReviewer: PropTypes.bool,
  pageId: PropTypes.number,
  pageType: PropTypes.string,
  element: PropTypes.object,
  hideDoi: PropTypes.bool,
};

AnalysisRenderer.defaultProps = {
  userInfo: '',
  isPublic: true,
  isLogin: false,
  isReviewer: false,
  pageId: null,
  pageType: 'reactions',
  element: null,
  hideDoi: false,
};

export default AnalysisRenderer;
