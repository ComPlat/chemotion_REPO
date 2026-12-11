import expect from 'expect';
import React from 'react';
import ReactDOM from 'react-dom';
import { act } from 'react-dom/test-utils';
import AnalysisIDLink from 'src/repo/chemrepo/analysis/AnalysisIDLink';
import AnalysisRenderer from 'src/repo/chemrepo/analysis/AnalysisRenderer';

// An analysis published with a scheme-only reaction keeps its DOI unregistered and
// has no dataset page, so its DOI is left out and its ID is not a link.
// AnalysisRenderer mounts portals (preview modal), which the server renderer rejects.
const renderHtml = (element) => {
  const container = document.createElement('div');
  act(() => { ReactDOM.render(element, container); });
  const html = container.innerHTML;
  ReactDOM.unmountComponentAtNode(container);
  return html;
};

describe('scheme-only analyses', () => {
  const analysis = {
    id: 7,
    pub_id: 4242,
    dataset_doi: '10.14272/ABC/CHMO0000593',
    extended_metadata: { kind: 'CHMO:0000593 | 1H NMR', content: { ops: [{ insert: '' }] } },
    children: [],
  };

  it('shows the analysis ID as plain text', () => {
    const html = renderHtml(<AnalysisIDLink analysis={analysis} isPublic noLink />);

    expect(html).toContain('CRD-4242');
    expect(html).not.toContain('<button');
  });

  it('links the analysis ID otherwise', () => {
    const html = renderHtml(<AnalysisIDLink analysis={analysis} isPublic />);

    expect(html).toContain('<button');
  });

  it('leaves out the analysis DOI', () => {
    const html = renderHtml(
      <AnalysisRenderer analysis={analysis} type="Container" isPublic hideDoi />
    );

    expect(html).not.toContain('Analysis DOI');
    expect(html).not.toContain(analysis.dataset_doi);
    expect(html).toContain('CRD-4242');
  });

  it('shows the analysis DOI otherwise', () => {
    const html = renderHtml(<AnalysisRenderer analysis={analysis} type="Container" isPublic />);

    expect(html).toContain(analysis.dataset_doi);
  });
});
