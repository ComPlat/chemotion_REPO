import expect from 'expect';
import React from 'react';
import ReactDOM from 'react-dom';
import { act } from 'react-dom/test-utils';
import MixtureComponents from 'src/repo/chemrepo/MixtureComponents';
import PublicSample from 'src/repo/chemrepo/PublicSample';
import { RenderAnalysisHeader } from 'src/repo/repoHome/common/analysis';

const renderHtml = (element) => {
  const container = document.createElement('div');
  act(() => { ReactDOM.render(element, container); });
  const html = container.innerHTML;
  ReactDOM.unmountComponentAtNode(container);
  return html;
};

// The shape Repo::MixtureComponents.serialize sends.
const components = [
  {
    id: 1,
    name: '',
    position: 0,
    material_group: 'solid',
    reference: true,
    equivalent: 1,
    amount_g: 0.0005,
    purity: 1,
    molecule: {
      id: 10, iupac_name: 'benzoic acid', sum_formular: 'C7H6O2', molecular_weight: 122.123, molecule_svg_file: 'a.svg',
    },
  },
  {
    id: 2,
    name: 'ethanol',
    position: 1,
    material_group: 'liquid',
    reference: false,
    equivalent: 2.5,
    amount_l: 0.000002,
    density: 0.789,
    purity: 1,
    molecule: { id: 11, iupac_name: 'ethanol', sum_formular: 'C2H6O', molecular_weight: 46.07 },
  },
];

describe('mixture components on the publication pages', () => {
  it('renders nothing for a sample without components', () => {
    expect(renderHtml(<MixtureComponents components={[]} />)).toEqual('');
  });

  it('lists solids and liquids with their structure, ratio and amounts', () => {
    const html = renderHtml(<MixtureComponents components={components} />);

    expect(html).toContain('Mixture Components (2)');
    expect(html).toContain('Solids');
    expect(html).toContain('Liquids');
    expect(html).toContain('/images/molecules/a.svg');
    // An unnamed component falls back to its molecule's IUPAC name.
    expect(html).toContain('benzoic acid');
    expect(html).toContain('122.12');
    expect(html).toContain('0.500'); // 0.0005 g as mg
    expect(html).toContain('0.002'); // 0.000002 L as mL
    expect(html).toContain('0.789 g/mL');
    expect(html).toContain('2.500');
    expect(html).toContain('>Ref<');
  });

  it('shows a stock solution by its stock concentration, apart from the total concentration', () => {
    const solution = {
      ...components[1],
      density: 0,
      starting_molarity_value: 2,
      starting_molarity_unit: 'mol/l',
      molarity_value: 0.5,
      molarity_unit: 'mol/l',
    };
    const html = renderHtml(
      <MixtureComponents components={[components[0], solution]} />,
    );

    expect(html).toContain('Density/Stock');
    expect(html).toContain('2000 mmol/L');
    expect(html).toContain('Total conc.');
    expect(html).toContain('500 mmol/L');
  });

  it('keeps a dilute concentration from rounding to zero', () => {
    const dilute = {
      ...components[1],
      density: 0,
      starting_molarity_value: 0.0002,
      molarity_value: 5e-9,
    };
    const html = renderHtml(<MixtureComponents components={[dilute]} />);

    expect(html).toContain('0.2 mmol/L');
    expect(html).toContain('5 nmol/L');
  });

  it('keeps the significant digits of a micromolar concentration', () => {
    const micromolar = {
      ...components[1],
      density: 0,
      starting_molarity_value: 2.5e-6,
    };
    const html = renderHtml(<MixtureComponents components={[micromolar]} />);

    expect(html).toContain('0.0025 mmol/L');
  });

  it('rounds the density', () => {
    const liquid = { ...components[1], density: 0.7890000000000001 };
    const html = renderHtml(<MixtureComponents components={[liquid]} />);

    expect(html).toContain('0.789 g/mL');
    expect(html).not.toContain('0.7890000000000001');
  });

  it('shows purity only when a component carries one other than 1', () => {
    expect(renderHtml(<MixtureComponents components={components} />)).not.toContain('Purity');

    const impure = [{ ...components[0], purity: 0.95 }, components[1]];
    expect(renderHtml(<MixtureComponents components={impure} />)).toContain('Purity');
  });

  it('names a mixture as such in the sample type', () => {
    const sample = {
      id: 5, doi: '10.14272/X.1', sample_type: 'Mixture', components, literatures: [], reaction_ids: [],
    };
    const html = renderHtml(
      <PublicSample
        sample={sample}
        element={{ molecule: {} }}
        pubData={{ id: 1 }}
        isPublished
        canComment={false}
        review={{}}
        handleCommentBtn={() => {}}
      />
    );

    expect(html).toContain('Mixture of 2 components');
    expect(html).not.toContain('Consists of molecule with defined structure');
  });

  describe('in a reaction product', () => {
    // The product's structure viewer fetches and parses its SVG, which Node can do neither
    // of; leave the request pending.
    const originalFetch = global.fetch;
    beforeEach(() => {
      global.fetch = () => new Promise(() => {});
    });
    afterEach(() => { global.fetch = originalFetch; });

    it('lists the components of a mixture product', () => {
      const product = {
        id: 6, showed_name: 'mix', sample_type: 'Mixture', components, molecule: {}, publication: { id: 2 },
      };
      const html = renderHtml(
        <RenderAnalysisHeader element={product} reactionId={1} isPublic onVersionChange={() => {}} />
      );

      expect(html).toContain('Mixture Components (2)');
      expect(html).toContain('benzoic acid');
    });
  });
});
