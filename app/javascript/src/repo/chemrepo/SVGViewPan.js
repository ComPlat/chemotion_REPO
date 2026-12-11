/* eslint-disable react/forbid-prop-types */
import React from 'react';
import PropTypes from 'prop-types';
import SVG from 'react-inlinesvg';

const NO_STRUCTURE = '/images/wild_card/no_image_180.svg';

// URL of a sample structure or reaction scheme file, or null when the record
// has none.
export const structureSvgPath = (svg, type) => {
  if (!svg || svg === '***') return null;
  return type === 'Reaction'
    ? `/images/reactions/${svg}`
    : `/images/samples/${svg}`;
};

const SvgPath = (svg, type) => structureSvgPath(svg, type) || NO_STRUCTURE;

// react-inlinesvg fetches the file and renders its `children` only when that
// request fails, so without them a structure whose file is missing leaves the
// reserved box completely blank. The files sit on a mounted volume that does
// not carry every published record, which makes an empty box a normal state
// rather than an edge case -- give it a placeholder to draw.
function SVGView({ svg, type, className }) {
  return (
    <SVG src={SvgPath(svg, type)} className={className} key={svg}>
      <span className="svg-view-missing" title="Structure image not available">
        <i className="fa fa-picture-o" aria-hidden="true" />
      </span>
    </SVG>
  );
}

SVGView.propTypes = {
  className: PropTypes.string.isRequired,
  svg: PropTypes.string.isRequired,
  type: PropTypes.string.isRequired,
};

export default SVGView;
