import { head, filter } from 'lodash';
import { isNmrPass, isDatasetPass } from 'src/repo/repoHome/RepoCommon';
import { CitationTypeEOL } from 'src/repo/others/CitationType';
import {
  isProductOfReactionVersion,
  validateYield,
} from 'src/repo/chemrepo/PublishCommon';
import {
  doStValidation,
  hasVersion,
} from 'src/repo/chemrepo/publication-utils';

// What goes into a submission and whether an element can go at all: shared by
// the single-reaction publish panel and the bulk submission of a selection.

const isTicked = (meta) =>
  !!meta && (meta.publish === true || meta.publish === 'true');

export const AnalysisIdstoPublish = (element) =>
  element
    .analysisArray()
    .filter((a) => isTicked(a.extended_metadata))
    .map((x) => x.id);

// The ticked analyses of a sample that fulfil everything a publication needs.
export const skimAnalysis = (sample) =>
  sample.analysisArray().filter((a) => {
    const meta = a.extended_metadata;
    return (
      isTicked(meta) &&
      (meta.kind || '') !== '' &&
      (meta.status || '') === 'Confirmed' &&
      isNmrPass(a, sample) &&
      isDatasetPass(a)
    );
  });

// Narrow the analyses of each sample of a reaction to those skimAnalysis keeps,
// so the submission sends only those. A sample without an analyses container
// has nothing to narrow.
export const skimReactionSamples = (reaction) => {
  reaction.samples.forEach((sample) => {
    const analyses = (sample.container?.children || []).find(
      (c) => c && c.container_type === 'analyses'
    );
    if (analyses) analyses.children = skimAnalysis(sample);
  });
};

export const analysesOf = (element) =>
  (
    head(
      filter(
        element?.container?.children || [],
        (o) => o.container_type === 'analyses',
      ),
    ) || {}
  ).children || [];

// Same checks the "Add to publication" checkbox uses to enable itself: the
// reaction level only validates the type, a product analysis validates
// everything the publication needs.
export const analysisPublishable = (analysis, product) => {
  const meta = analysis.extended_metadata || {};
  if ((meta.kind || '').split('|').length < 2) return false;
  if (!product) return true;
  return (
    (meta.status || '') === 'Confirmed' &&
    isNmrPass(analysis, product) &&
    isDatasetPass(analysis)
  );
};

// Tick every analysis that already fulfils the conditions, so nothing valid is
// left behind by accident. An analysis someone unticked keeps `publish: false`
// and is not ticked again.
const preselectAnalyses = (analyses, product) => {
  analyses.forEach((analysis) => {
    const meta = analysis.extended_metadata;
    if (!meta || (meta.publish !== undefined && meta.publish !== null)) return;
    if (analysisPublishable(analysis, product)) meta.publish = true;
  });
};

export const preselectReactionAnalyses = (reaction) => {
  preselectAnalyses(analysesOf(reaction), null);
  (reaction.products || []).forEach((product) =>
    preselectAnalyses(analysesOf(product), product),
  );
};

/* ── bulk submission ─────────────────────────────────── */

// The categorised references of an element, the ones the publish panels tick
// by default; `literatures` is the map the element fetchers attach.
export const defaultRefIds = (element) => {
  const ids = [];
  (element.literatures || new Map()).forEach((lit) => {
    const { litype } = lit;
    if (typeof litype !== 'undefined' && !CitationTypeEOL.includes(litype))
      ids.push(lit.literal_id);
  });
  return [...new Set(ids)];
};

// A linked analysis is submitted by its link, as RepositoryFetcher does.
const submittedId = (a) => a.link_id || a.id;

const reactionAnalyses = (reaction) =>
  reaction
    .analysisArray()
    .filter(
      (a) => isTicked(a.extended_metadata) && analysisPublishable(a, null),
    );

export const bulkAnalysesIds = (element) => {
  if (element.type === 'sample') return skimAnalysis(element).map(submittedId);
  return (element.samples || []).reduce(
    (acc, s) => acc.concat(skimAnalysis(s).map(submittedId)),
    reactionAnalyses(element).map(submittedId),
  );
};

const tagData = (element) => (element.tag && element.tag.taggable_data) || {};

const check = (label, value, message) => ({
  label,
  value: !!value,
  message: value ? '' : message,
});

// Reasons an element cannot go with the others. Each is fixed in the element
// itself, or the element is submitted on its own panel, which offers what the
// bulk submission does not (new versions, analysis choice, scheme only).
const commonChecks = (element) => {
  const data = tagData(element);
  return [
    check(
      'Not submitted yet',
      !data.publication && !data.public_sample && !data.public_reaction,
      'Already submitted or published',
    ),
    check(
      'Not a new version',
      !hasVersion(element),
      'New versions are submitted from their own publish panel',
    ),
  ];
};

// sample id => labels of the given reactions it belongs to: submitting a
// reaction copies all of its samples, so these must not go a second time.
export const reactionMaterialsOf = (elements) => {
  const result = {};
  elements
    .filter((el) => el.type === 'reaction')
    .forEach((reaction) => {
      [
        ...(reaction.starting_materials || []),
        ...(reaction.reactants || []),
        ...(reaction.solvents || []),
        ...(reaction.purification_solvents || []),
        ...(reaction.products || []),
      ].forEach((s) => {
        (result[s.id] = result[s.id] || []).push(reaction.short_label);
      });
    });
  return result;
};

// `productOf`: the labels of the reactions the sample is a product of. A
// product is submitted with its reaction, or on its own from its own panel.
// `materialOf`: the submitted reactions it goes with, see reactionMaterialsOf;
// `partOf`: the selected reactions that are not submitted. A sample of a
// selected reaction is never submitted alone, it goes with the reaction.
export const bulkSampleChecks = (
  sample,
  { productOf = [], productOfReactionVersion, materialOf = [], partOf = [] },
) => [
  ...commonChecks(sample),
  check(
    'You may publish it',
    sample.can_publish,
    'You do not have the permission to publish it',
  ),
  check(
    'Not a polymer',
    !sample._contains_residues, // eslint-disable-line no-underscore-dangle
    'Polymer structures cannot be published',
  ),
  check(
    'Not a reaction product',
    materialOf.length > 0 ||
      partOf.length > 0 ||
      (productOf.length === 0 && !productOfReactionVersion),
    productOf.length > 0
      ? `Product of ${productOf.join(', ')}: submit it from its own publish panel`
      : 'It is submitted with its reaction',
  ),
  check(
    'Not in a selected reaction',
    materialOf.length === 0 && partOf.length === 0,
    materialOf.length > 0
      ? `Submitted with ${materialOf.join(', ')}`
      : `Part of ${partOf.join(', ')}: submit it with the reaction`,
  ),
  check(
    'Valid analyses',
    skimAnalysis(sample).length > 0,
    'No valid analyses for publication',
  ),
];

const zeroAmounts = (label, samples) =>
  (samples || [])
    .filter((s) => !s.amount?.value)
    .map((s) => check(label, false, `${s.molecule_iupac_name}: amount is 0`));

export const bulkReactionChecks = (reaction, { noSolvent, noAmountYield }) => {
  const { notPublishable } = reaction;
  const checks = [
    ...commonChecks(reaction),
    check(
      'Products may be published',
      !notPublishable,
      `Product(s) ${(notPublishable || []).map((s) => s.short_label).join()} not publishable`,
    ),
    check(
      'Reaction type specified',
      reaction.rxno && reaction.rxno.length > 0,
      'Reaction type is missing',
    ),
    check(
      'Has starting materials',
      reaction.starting_materials?.length > 0,
      'Starting material is missing',
    ),
    check('Has products', reaction.products?.length > 0, 'Product is missing'),
  ];
  if (!noSolvent) {
    checks.push(
      check(
        'Has solvents',
        reaction.solvents?.length > 0,
        'Solvent is missing',
      ),
    );
  }
  if (doStValidation(reaction)) {
    checks.push(
      ...zeroAmounts('Starting material amount', reaction.starting_materials),
    );
  }
  if (!noAmountYield) {
    checks.push(...zeroAmounts('Product amount', reaction.products));
    validateYield(reaction).forEach((v) =>
      checks.push(check('Product yield', false, v.message)),
    );
  }
  const hasAnalyses =
    reactionAnalyses(reaction).length > 0 ||
    (reaction.products || []).some((p) => skimAnalysis(p).length > 0);
  checks.push(
    check('Valid analyses', hasAnalyses, 'No valid analyses for publication'),
  );
  return checks;
};

export const elementKey = (element) => `${element.type}-${element.id}`;

// The checks of every loaded element. `excluded`: the keys the user unticked.
// Only a reaction that is ticked and passes its own checks is submitted; the
// samples of every selected reaction are held back all the same.
export const bulkChecksByKey = (
  elements,
  { excluded, productsOf, noSolvent, noAmountYield },
) => {
  const result = {};
  const submitted = [];
  const held = [];
  elements
    .filter((el) => el.type === 'reaction')
    .forEach((reaction) => {
      const key = elementKey(reaction);
      result[key] = bulkReactionChecks(reaction, { noSolvent, noAmountYield });
      const goes = !excluded.has(key) && result[key].every((c) => c.value);
      (goes ? submitted : held).push(reaction);
    });
  const materialsOf = reactionMaterialsOf(submitted);
  const partsOf = reactionMaterialsOf(held);
  elements
    .filter((el) => el.type === 'sample')
    .forEach((sample) => {
      result[elementKey(sample)] = bulkSampleChecks(sample, {
        productOf: productsOf[sample.id] || [],
        productOfReactionVersion: isProductOfReactionVersion(sample),
        materialOf: materialsOf[sample.id] || [],
        partOf: partsOf[sample.id] || [],
      });
    });
  return result;
};
