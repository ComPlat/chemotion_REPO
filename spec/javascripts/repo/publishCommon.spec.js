import expect from 'expect';
import {
  isProductOfReactionVersion, isPublishedWithReaction, reactionReviewValidates
} from 'src/repo/chemrepo/PublishCommon';

const withTag = (data) => ({ tag: { taggable_data: data } });

describe('PublishCommon', () => {
  describe('isProductOfReactionVersion', () => {
    it('is true for a new version that came with its reaction', () => {
      const sample = withTag({ previous_version: { id: 1 }, reaction_id: 2 });

      expect(isProductOfReactionVersion(sample)).toBe(true);
    });

    it('is false for a product versioned on its own', () => {
      const sample = withTag({ previous_version: { id: 1 }, reaction_id: 2, replace_in_publication: true });

      expect(isProductOfReactionVersion(sample)).toBe(false);
    });

    it('is false for a sample that is not a new version', () => {
      expect(isProductOfReactionVersion(withTag({ reaction_id: 2 }))).toBe(false);
    });

    it('is false for a sample without a tag', () => {
      expect(isProductOfReactionVersion({})).toBe(false);
    });
  });

  describe('isPublishedWithReaction', () => {
    it('is true for a product of a reaction', () => {
      expect(isPublishedWithReaction(withTag({ reaction_id: 2 }))).toBe(true);
    });

    it('is false for a product versioned on its own', () => {
      const sample = withTag({ previous_version: { id: 1 }, reaction_id: 2, replace_in_publication: true });

      expect(isPublishedWithReaction(sample)).toBe(false);
    });

    it('is false for a sample without a reaction', () => {
      expect(isPublishedWithReaction(withTag({ previous_version: { id: 1 } }))).toBe(false);
    });
  });

  describe('reactionReviewValidates', () => {
    it('only asks a scheme-only reaction for nothing', () => {
      const reaction = { rxno: '', publication: { taggable_data: { scheme_only: true } } };

      expect(reactionReviewValidates(reaction)).toEqual([]);
    });

    it('reports a missing reaction type, starting material and product', () => {
      const reaction = {
        rxno: '',
        container: { children: [{ container_type: 'analyses', children: [] }] },
        starting_materials: [],
        products: [],
      };

      expect(reactionReviewValidates(reaction).map(v => v.name))
        .toEqual(['reaction_type', 'start_material', 'product', 'analyses']);
    });
  });
});
