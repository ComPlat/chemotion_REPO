export function copyToClipboard(text) {
  return navigator?.clipboard?.writeText(text)?.catch((err) => {
    console.error('Failed to copy to clipboard:', err);
  });
}
