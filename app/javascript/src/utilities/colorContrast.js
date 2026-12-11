// Picks the text colour that stays readable on a user-chosen badge colour:
// white or black, whichever contrasts more (WCAG relative luminance).
const DARK_TEXT = '#000000';
const LIGHT_TEXT = '#ffffff';

const channel = (value) => {
  const c = value / 255;
  return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
};

const luminance = (hex) => {
  const [r, g, b] = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16));
  return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b);
};

const contrast = (a, b) => {
  const [hi, lo] = [luminance(a), luminance(b)].sort((x, y) => y - x);
  return (hi + 0.05) / (lo + 0.05);
};

// Colours other than #rrggbb fall back to white, the previous behaviour.
export default function readableTextColor(background) {
  if (!/^#[0-9a-f]{6}$/i.test(background || '')) return LIGHT_TEXT;
  return contrast(background, LIGHT_TEXT) >= contrast(background, DARK_TEXT) ? LIGHT_TEXT : DARK_TEXT;
}
