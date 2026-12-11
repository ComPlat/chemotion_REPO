import expect from 'expect';
import Immutable from 'immutable';
import {
  bulkAnalysesIds, bulkChecksByKey, bulkReactionChecks, bulkSampleChecks, defaultRefIds, reactionMaterialsOf,
  skimReactionSamples
} from 'src/repo/chemrepo/publish-selection';

const MS = 'CHMO:0000470 | mass spectrometry (MS)';

const analysis = (id, meta = {}, extra = {}) => ({
  id,
  extended_metadata: {
    kind: MS, status: 'Confirmed', publish: true, content: '{"ops":[{"insert":"m/z"}]}', ...meta
  },
  children: [{
    attachments: [{ filename: 'ms.png' }],
    extended_metadata: { instrument: 'MS-1' },
    is_deleted: false,
  }],
  ...extra,
});

const element = (type, analyses, props = {}) => ({
  type,
  molecule: { sum_formular: 'C6H6' },
  container: { children: [{ container_type: 'analyses', children: analyses }] },
  analysisArray() { return analyses; },
  ...props,
});

const failed = (checks) => checks.filter((c) => !c.value).map((c) => c.message);

describe('publish-selection', () => {
  describe('skimReactionSamples', () => {
    it('keeps the ticked, complete analyses of each sample', () => {
      const sample = element('sample', [analysis(1), analysis(2, { publish: false })]);
      skimReactionSamples({ samples: [sample] });

      expect(sample.container.children[0].children.map((a) => a.id)).toEqual([1]);
    });

    it('passes over a sample without an analyses container', () => {
      const bare = { ...element('sample', []), container: { children: [] } };
      const noContainer = { ...element('sample', []), container: undefined };

      expect(() => skimReactionSamples({ samples: [bare, noContainer] })).not.toThrow();
    });
  });

  describe('bulkAnalysesIds', () => {
    it('takes the ticked, complete analyses of a sample, a linked one by its link', () => {
      const sample = element('sample', [
        analysis(1),
        analysis(2, { publish: false }),
        analysis(3, { status: 'Unconfirmed' }),
        analysis(4, {}, { link_id: 40 }),
      ]);

      expect(bulkAnalysesIds(sample)).toEqual([1, 40]);
    });

    it('adds the complete analyses of the reaction samples to the ticked reaction ones', () => {
      const product = element('sample', [analysis(10), analysis(11, { status: '' })]);
      const reaction = element('reaction', [analysis(1), analysis(2, { kind: '' })], { samples: [product] });

      expect(bulkAnalysesIds(reaction)).toEqual([1, 10]);
    });
  });

  describe('defaultRefIds', () => {
    it('keeps the categorised references only', () => {
      const literatures = new Immutable.Map([
        [1, { literal_id: 1, litype: 'citedOwn' }],
        [2, { literal_id: 2, litype: 'cited' }],
        [3, { literal_id: 3 }],
      ]);

      expect(defaultRefIds({ literatures })).toEqual([1]);
    });
  });

  describe('bulkSampleChecks', () => {
    const sample = (props = {}, analyses = [analysis(1)]) => element('sample', analyses, { can_publish: true, ...props });

    it('passes a publishable sample', () => {
      expect(failed(bulkSampleChecks(sample(), { productOfReactionVersion: false }))).toEqual([]);
    });

    it('refuses a reaction product', () => {
      const checks = bulkSampleChecks(sample(), { productOf: ['NJ-R114'], productOfReactionVersion: false });

      expect(failed(checks)).toEqual(['Product of NJ-R114: submit it from its own publish panel']);
    });

    it('refuses a material of a selected reaction, which is submitted with it', () => {
      const reaction = {
        type: 'reaction', short_label: 'NJ-R1', starting_materials: [{ id: 7 }], reactants: [], solvents: [{ id: 8 }],
        purification_solvents: [{ id: 9 }]
      };
      const materialsOf = reactionMaterialsOf([reaction, sample({ id: 7 })]);
      const checks = bulkSampleChecks(sample(), { productOfReactionVersion: false, materialOf: materialsOf[7] });

      expect(materialsOf).toEqual({ 7: ['NJ-R1'], 8: ['NJ-R1'], 9: ['NJ-R1'] });
      expect(failed(checks)).toEqual(['Submitted with NJ-R1']);
    });

    it('refuses a submitted sample, a new version and one without valid analyses', () => {
      const checks = bulkSampleChecks(
        sample({ tag: { taggable_data: { publication: {}, previous_version: { id: 1 } } } }, []),
        { productOfReactionVersion: false }
      );

      expect(failed(checks)).toEqual([
        'Already submitted or published',
        'New versions are submitted from their own publish panel',
        'No valid analyses for publication',
      ]);
    });
  });

  describe('bulkReactionChecks', () => {
    const product = element('sample', [analysis(10)], {
      can_publish: true, amount: { value: 1 }, equivalent: 0.5, molecule_iupac_name: 'benzene'
    });
    const reaction = (props = {}) => element('reaction', [], {
      rxno: 'RXNO:1',
      starting_materials: [{ amount: { value: 1 } }],
      solvents: [{}],
      products: [product],
      samples: [product],
      notPublishable: false,
      ...props,
    });

    it('passes a complete reaction', () => {
      expect(failed(bulkReactionChecks(reaction(), {}))).toEqual([]);
    });

    it('reports what is missing', () => {
      const checks = bulkReactionChecks(reaction({ rxno: '', solvents: [] }), {});

      expect(failed(checks)).toEqual(['Reaction type is missing', 'Solvent is missing']);
    });

    it('skips the solvent check on request', () => {
      expect(failed(bulkReactionChecks(reaction({ solvents: [] }), { noSolvent: true }))).toEqual([]);
    });
  });

  describe('bulkChecksByKey', () => {
    const sample = (id) => element('sample', [analysis(id)], {
      id, can_publish: true, amount: { value: 1 }, equivalent: 0.5, molecule_iupac_name: `s${id}`
    });
    const material = sample(7);
    const product = sample(10);
    const reaction = (props = {}) => element('reaction', [], {
      id: 1,
      short_label: 'NJ-R1',
      rxno: 'RXNO:1',
      starting_materials: [material],
      solvents: [{}],
      products: [product],
      samples: [material, product],
      notPublishable: false,
      ...props,
    });
    const checks = (elements, excluded = []) => bulkChecksByKey(elements, {
      excluded: new Set(excluded), productsOf: { 10: ['NJ-R1'] }
    });

    it('holds back the material and the product of a submitted reaction', () => {
      const result = checks([reaction(), material, product]);

      expect(failed(result['reaction-1'])).toEqual([]);
      expect(failed(result['sample-7'])).toEqual(['Submitted with NJ-R1']);
      expect(failed(result['sample-10'])).toEqual(['Submitted with NJ-R1']);
    });

    it('holds back the samples of a reaction that cannot be submitted', () => {
      const result = checks([reaction({ rxno: '' }), material, product]);
      const part = ['Part of NJ-R1: submit it with the reaction'];

      expect(failed(result['sample-7'])).toEqual(part);
      expect(failed(result['sample-10'])).toEqual(part);
    });

    it('holds back the samples of an unticked reaction', () => {
      const result = checks([reaction(), material], ['reaction-1']);

      expect(failed(result['sample-7'])).toEqual(['Part of NJ-R1: submit it with the reaction']);
    });
  });
});
