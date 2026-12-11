import expect from 'expect';

const { getAttachmentFromContainer } = require('../../../app/javascript/src/utilities/imageHelper');

const containerOf = (...attachments) => ({
  children: [{ container_type: 'dataset', attachments }],
});

const attachment = (props) => ({ thumb: true, ...props });

describe('getAttachmentFromContainer', () => {
  // The production case from reaction 18852. Both images were touched by one
  // save, 70ms apart, so the formatted updated_at arrives identical for both
  // and only updated_at_micros can separate them.
  const peak = attachment({
    id: 690446,
    filename: 'SVS-1268-A-2-2_11.peak.png',
    updated_at: '12.08.2026, 13:51:16 +0000',
    updated_at_micros: 1786542676738642,
  });
  const edited = attachment({
    id: 693871,
    filename: 'SVS-1268-A-2-2_11.processed_1.edit.png',
    updated_at: '12.08.2026, 13:51:16 +0000',
    updated_at_micros: 1786542676808664,
  });

  it('picks the image updated last, 70ms apart inside the same second', () => {
    expect(getAttachmentFromContainer(containerOf(peak, edited)).id).toBe(edited.id);
  });

  it('picks the same image whichever order the api returns them in', () => {
    expect(getAttachmentFromContainer(containerOf(edited, peak)).id).toBe(edited.id);
  });

  it('orders by updated_at, not by id', () => {
    // The older row edited later: the higher id must not win on its own.
    const touchedLater = attachment({ ...peak, updated_at_micros: 1786542676908664 });
    expect(getAttachmentFromContainer(containerOf(touchedLater, edited)).id).toBe(touchedLater.id);
  });

  it('falls back to the formatted timestamp when micros are absent', () => {
    const older = attachment({ id: 1, filename: 'a.png', updated_at: '11.08.2026, 13:51:16 +0000' });
    const newer = attachment({ id: 2, filename: 'b.png', updated_at: '12.08.2026, 13:51:16 +0000' });
    expect(getAttachmentFromContainer(containerOf(newer, older)).id).toBe(newer.id);
  });

  it('breaks a genuine tie with the newer row rather than array order', () => {
    const a = attachment({ id: 10, filename: 'a.png', updated_at_micros: 1786542676738642 });
    const b = attachment({ id: 11, filename: 'b.png', updated_at_micros: 1786542676738642 });
    expect(getAttachmentFromContainer(containerOf(b, a)).id).toBe(b.id);
    expect(getAttachmentFromContainer(containerOf(a, b)).id).toBe(b.id);
  });

  it('prefers a combined image over a more recently updated one', () => {
    const combined = attachment({
      id: 1,
      filename: 'SVS-1268-A-2-2_11.combined.png',
      updated_at_micros: 1,
    });
    expect(getAttachmentFromContainer(containerOf(combined, edited)).id).toBe(combined.id);
  });

  it('ignores attachments without a thumbnail', () => {
    const nmrium = attachment({
      thumb: false,
      id: 999999,
      filename: 'SVS-1268-A-2-2_11.processed_1.nmrium',
      updated_at_micros: 1786542676999999,
    });
    expect(getAttachmentFromContainer(containerOf(peak, edited, nmrium)).id).toBe(edited.id);
  });

  it('returns null when no attachment has a thumbnail', () => {
    expect(getAttachmentFromContainer(containerOf(attachment({ thumb: false, id: 1 })))).toBe(null);
  });
});

// Tells "no preview image" (files, none with a thumbnail) apart from
// "no attachment" (no files at all) in the analysis header.
describe('containerHasFiles', () => {
  // eslint-disable-next-line global-require
  const { containerHasFiles } = require('src/utilities/imageHelper');
  const dataset = (attachments) => ({ container_type: 'dataset', attachments });

  it('is true for a dataset file without a thumbnail', () => {
    const analysis = { children: [dataset([{ id: 1, thumb: false, filename: 'KT-228.jdx' }])] };

    expect(containerHasFiles(analysis)).toBe(true);
  });

  it('is false for empty datasets', () => {
    expect(containerHasFiles({ children: [dataset([]), dataset(undefined)] })).toBe(false);
  });

  it('ignores files marked for deletion', () => {
    const analysis = { children: [dataset([{ id: 1, is_deleted: true }])] };

    expect(containerHasFiles(analysis)).toBe(false);
  });

  it('is false without a container', () => {
    expect(containerHasFiles(undefined)).toBe(false);
  });
});
