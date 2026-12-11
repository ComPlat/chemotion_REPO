// Stands in for the thumbnail of a file that has none - a JCAMP, a zip, an
// office document - so the row says what kind of file it is rather than
// "no attachment", which reads as if the file were missing. Built inline: a
// new file under public/images would not reach production.
const extensionOf = (filename) => {
  const match = /\.([a-z0-9]{1,5})$/i.exec(filename || '');
  return match ? match[1].toUpperCase() : 'FILE';
};

const filePlaceholderSrc = (filename) => {
  const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="180" height="180" viewBox="0 0 180 180">'
    + '<path d="M50 20h56l34 34v106H50z" fill="#f5f5f5" stroke="#888" stroke-width="4" stroke-linejoin="round"/>'
    + '<path d="M106 20v34h34" fill="none" stroke="#888" stroke-width="4" stroke-linejoin="round"/>'
    + '<text x="95" y="112" font-size="26" font-weight="bold" text-anchor="middle" '
    + `font-family="sans-serif" fill="#555">${extensionOf(filename)}</text>`
    + '<text x="95" y="140" font-size="14" text-anchor="middle" font-family="sans-serif" fill="#777">'
    + 'no preview</text></svg>';
  return `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
};

// For an analysis whose files include no image: same look as
// no_attachment.svg, but it does not claim the files are missing.
export const noPreviewImageSrc = () => {
  const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="180" height="180">'
    + '<rect x="2" y="2" width="176" height="176" fill="#ffffff" stroke="#ffffff" stroke-width="2"/>'
    + '<text x="50%" y="50%" font-size="18" text-anchor="middle" font-family="monospace, sans-serif" fill="#000000">'
    + '<tspan x="50%" dy="-0.2em">no preview</tspan><tspan x="50%" dy="1.2em">image</tspan></text></svg>';
  return `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
};

export default filePlaceholderSrc;
