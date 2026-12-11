/* eslint-disable react/forbid-prop-types */
import React from 'react';
import PropTypes from 'prop-types';
import { Button } from 'react-bootstrap';
import { ClipboardCopyBtn } from 'src/repo/repoHome/RepoCommon';

/**
 * Component to render the Analysis ID link section
 * @param {Object} props - Component properties
 * @returns {React.ReactElement} Analysis ID link section
 */
const AnalysisIDLink = ({
  analysis, isPublic, insText, noLink
}) => {
  const instrumentTextStyle = {
    marginLeft: '30px',
    display: 'inline-block',
    fontWeight: 'bold',
  };

  // The analysis of a scheme-only reaction has no dataset page to link to.
  if (noLink) {
    return (
      <div className="sub-title d-flex align-items-center">
        <b>Analysis ID:</b>
        <span className="ms-1">{`CRD-${analysis.pub_id}`}</span>
        {isPublic === false && <span style={instrumentTextStyle}>{insText}</span>}
      </div>
    );
  }

  return isPublic === false ? (
    <div className="sub-title d-flex align-items-center">
      <b>Analysis ID:</b>
      <Button
        variant="link"
        size="sm"
        onClick={() => {
          window.location = `/pid/${analysis.pub_id}`;
        }}
      >
        CRD-{analysis.pub_id}
      </Button>
      <ClipboardCopyBtn
        text={`https://www.chemotion-repository.net/pid/${analysis.pub_id}`}
      />
      <span style={instrumentTextStyle}>{insText}</span>
    </div>
  ) : (
    <div className="sub-title d-flex align-items-center">
      <b>Analysis ID:</b>
      <Button
        variant="link"
        size="sm"
        onClick={() => {
          window.location = `/pid/${analysis.pub_id}`;
        }}
      >
        CRD-{analysis.pub_id}
      </Button>
      <ClipboardCopyBtn
        text={`https://www.chemotion-repository.net/pid/${analysis.pub_id}`}
      />
    </div>
  );
};

AnalysisIDLink.propTypes = {
  analysis: PropTypes.object.isRequired,
  isPublic: PropTypes.bool.isRequired,
  insText: PropTypes.string,
  noLink: PropTypes.bool,
};

AnalysisIDLink.defaultProps = {
  insText: '',
  noLink: false,
};

export default AnalysisIDLink;
