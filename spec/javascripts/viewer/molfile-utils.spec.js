import expect from 'expect';

import molfileHasAtoms from '../../../app/javascript/src/components/viewer/molfile-utils';

// The empty structure the editors use as their "blank canvas" default; it used
// to be passed to the 3D viewer, which then failed with "No atoms found".
const EMPTY_V2000 = '\n  noname\n\n  0  0  0  0  0  0  0  0  0  0999 V2000\nM  END\n';

const V2000 = [
  '',
  '  Ketcher 02132011062D 1   1.00000     0.00000     0',
  '',
  ' 14 16  0     0  0            999 V2000',
  '    5.1250   -4.1750    0.0000 C   0  0  0  0  0  0  0  0  0  0  0  0',
  'M  END',
].join('\n');

// V3000 always writes zeros on the V2000-style counts line; the real counts
// live in the "M  V30 COUNTS" line.
const V3000 = [
  'structure.cdx',
  '  ChemDraw08031712402D',
  '',
  '  0  0  0     0  0              0 V3000',
  'M  V30 BEGIN CTAB',
  'M  V30 COUNTS 54 56 6 0 1',
  'M  V30 END CTAB',
  'M  END',
].join('\r\n');

describe('molfileHasAtoms', () => {
  it('accepts a V2000 molfile with atoms', () => {
    expect(molfileHasAtoms(V2000)).toBe(true);
  });

  it('accepts a V3000 molfile with atoms', () => {
    expect(molfileHasAtoms(V3000)).toBe(true);
  });

  it('handles counts lines without leading whitespace', () => {
    const wide = V2000.replace(' 14 16  0', '100 99  0');
    expect(molfileHasAtoms(wide)).toBe(true);
  });

  it('rejects the empty editor default', () => {
    expect(molfileHasAtoms(EMPTY_V2000)).toBe(false);
  });

  it('rejects a V3000 molfile without a COUNTS line', () => {
    expect(molfileHasAtoms(V3000.replace(/^M {2}V30 COUNTS.*$/m, ''))).toBe(false);
  });

  it('rejects missing, blank and truncated content', () => {
    expect(molfileHasAtoms(null)).toBe(false);
    expect(molfileHasAtoms(undefined)).toBe(false);
    expect(molfileHasAtoms('')).toBe(false);
    expect(molfileHasAtoms('title\nprogram')).toBe(false);
  });

  it('rejects non-string input', () => {
    expect(molfileHasAtoms(42)).toBe(false);
    expect(molfileHasAtoms({})).toBe(false);
  });
});
