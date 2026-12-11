// V3000 keeps the real counts in a "M  V30 COUNTS <atoms> <bonds> ..." line;
// its V2000-style counts line is always zero and must not be trusted.
const V3000_COUNTS = /^M\s+V30\s+COUNTS\s+(\d+)/im;

/**
 * A molfile without atoms makes JSmol bail out with "No atoms found for file
 * null type Mol", so callers use this to hide the 3D viewer instead of opening
 * an empty one.
 *
 * @param {string} molfile
 * @returns {boolean}
 */
const molfileHasAtoms = (molfile) => {
  if (!molfile || typeof molfile !== 'string') return false;

  if (/V3000/i.test(molfile)) {
    const counts = molfile.match(V3000_COUNTS);
    return counts ? parseInt(counts[1], 10) > 0 : false;
  }

  // V2000: 3 header lines, then the counts line starting with the atom count
  const countsLine = molfile.split(/\r?\n/)[3];
  return parseInt(countsLine, 10) > 0;
};

export default molfileHasAtoms;
