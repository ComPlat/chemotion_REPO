/* eslint-disable react/forbid-prop-types */
import React, { useState } from 'react';
import PropTypes from 'prop-types';
import { Card, Collapse, Table } from 'react-bootstrap';
import Formula from 'src/repo/others/Formula';
import { CommentBtn, ToggleIndicator } from 'src/repo/repoHome/RepoCommon';

const GROUPS = [
  { key: 'solid', title: 'Solids' },
  { key: 'liquid', title: 'Liquids' },
];

// Amounts are stored in g, L and mol; the table shows mg, mL and mmol like the reaction table.
const scaled = (value, multi, precision) => {
  const num = Number(value);
  return value != null && num ? (num * multi).toFixed(precision) : ' - ';
};

const componentName = (component) =>
  component.name ||
  component.molecule?.iupac_name ||
  component.molecule?.sum_formular ||
  '';

// Concentrations are stored in mol/L; MyDB shows them in mmol/L with up to four fraction digits,
// so do the same, and use nmol/L for anything below 1 µmol/L that would round to zero.
const fourDigits = (num) => Number(num.toFixed(4));
const concentration = (value) => {
  const mmol = Number(value) * 1000;
  return mmol >= 0.001
    ? `${fourDigits(mmol)} mmol/L`
    : `${fourDigits(mmol * 1e6)} nmol/L`;
};

// A liquid is given by its density or by the concentration of its stock solution, as in the
// mixture editor in MyDB; molarity_value is the concentration in the mixture, not the stock.
const densityOrStock = (component) => {
  if (Number(component.density) > 0) {
    return `${Number(component.density).toFixed(3)} g/mL`;
  }
  if (Number(component.starting_molarity_value) > 0) {
    return concentration(component.starting_molarity_value);
  }
  return ' - ';
};

const totalConcentration = (component) =>
  Number(component.molarity_value) > 0
    ? concentration(component.molarity_value)
    : ' - ';

const isReference = (component) =>
  component.reference === true || component.reference === 'true';

// Plain-text summary handed to the review comment modal as the commented content.
const commentSummary = (components) =>
  components
    .map((component) => {
      const ratio = scaled(component.equivalent, 1, 3).trim();
      return `${componentName(component)} (${component.molecule?.sum_formular || ''}): ratio ${ratio}`;
    })
    .join('; ');

function ComponentRow({ component, showPurity }) {
  const { molecule = {} } = component;
  const svg = molecule.molecule_svg_file;
  const mw = Number(molecule.molecular_weight);
  return (
    <tr>
      <td style={{ width: '12%' }}>
        {svg && (
          <img
            src={`/images/molecules/${svg}`}
            alt={componentName(component)}
            style={{ maxHeight: '60px', maxWidth: '100%' }}
          />
        )}
      </td>
      <td style={{ wordBreak: 'break-word' }}>
        {componentName(component)}
        {isReference(component) && (
          <span className="badge bg-info ms-2">Ref</span>
        )}
      </td>
      <td>
        <Formula formula={molecule.sum_formular} />
      </td>
      <td style={{ textAlign: 'center' }}>{mw ? mw.toFixed(2) : ' - '}</td>
      <td style={{ textAlign: 'center' }}>{densityOrStock(component)}</td>
      <td style={{ textAlign: 'center' }}>{totalConcentration(component)}</td>
      <td style={{ textAlign: 'center' }}>
        {scaled(component.amount_g, 1000, 3)}
      </td>
      <td style={{ textAlign: 'center' }}>
        {scaled(component.amount_l, 1000, 3)}
      </td>
      <td style={{ textAlign: 'center' }}>
        {scaled(component.amount_mol, 1000, 3)}
      </td>
      <td style={{ textAlign: 'center' }}>
        {scaled(component.equivalent, 1, 3)}
      </td>
      {showPurity && (
        <td style={{ textAlign: 'center' }}>
          {scaled(component.purity, 1, 3)}
        </td>
      )}
    </tr>
  );
}

ComponentRow.propTypes = {
  component: PropTypes.object.isRequired,
  showPurity: PropTypes.bool.isRequired,
};

// Read-only list of a mixture sample's components, grouped into solids and liquids as the
// mixture editor in MyDB groups them. Renders nothing for a sample without components.
function MixtureComponents({
  components,
  canComment,
  handleCommentBtn,
  review,
  review_info: reviewInfo,
}) {
  const [show, setShow] = useState(true);
  if (!components || components.length === 0) return null;

  // Purity defaults to 1, and MyDB hides the column unless asked for it; show it only
  // when some component carries a different purity.
  const showPurity = components.some(
    (c) => c.purity != null && Number(c.purity) !== 1,
  );
  const columns = showPurity ? 11 : 10;
  const groups = GROUPS.map((group) => ({
    ...group,
    rows: components.filter(
      (c) => (c.material_group === 'liquid' ? 'liquid' : 'solid') === group.key,
    ),
  })).filter((group) => group.rows.length > 0);

  return (
    <div className="mb-3">
      <ToggleIndicator
        onClick={() => setShow(!show)}
        name={`Mixture Components (${components.length})`}
        indicatorStyle={show ? 'down' : 'right'}
      />
      <CommentBtn
        canComment={canComment}
        review={review}
        review_info={reviewInfo}
        field="Mixture Components"
        orgInfo={commentSummary(components)}
        onShow={handleCommentBtn}
      />
      <Card
        style={{ border: 'none' }}
        id="collapsible-panel-mixture-components"
        className="fs-6 fw-normal"
      >
        <Collapse in={show}>
          <Card.Body style={{ fontSize: '90%', paddingBottom: 'unset' }}>
            <Table responsive>
              <thead>
                <tr>
                  <th aria-label="Structure" />
                  <th>Name</th>
                  <th>Formula</th>
                  <th style={{ textAlign: 'center' }}>MW [g/mol]</th>
                  <th style={{ textAlign: 'center' }}>Density/Stock</th>
                  <th style={{ textAlign: 'center' }}>Total conc.</th>
                  <th style={{ textAlign: 'center' }}>Amount [mg]</th>
                  <th style={{ textAlign: 'center' }}>Volume [mL]</th>
                  <th style={{ textAlign: 'center' }}>Amount [mmol]</th>
                  <th style={{ textAlign: 'center' }}>Ratio</th>
                  {showPurity && (
                    <th style={{ textAlign: 'center' }}>Purity</th>
                  )}
                </tr>
              </thead>
              {groups.map((group) => (
                <tbody key={group.key}>
                  <tr>
                    <td colSpan={columns}>
                      <b>{group.title}</b>
                    </td>
                  </tr>
                  {group.rows.map((component) => (
                    <ComponentRow
                      key={component.id}
                      component={component}
                      showPurity={showPurity}
                    />
                  ))}
                </tbody>
              ))}
            </Table>
          </Card.Body>
        </Collapse>
      </Card>
    </div>
  );
}

MixtureComponents.propTypes = {
  components: PropTypes.arrayOf(PropTypes.object),
  canComment: PropTypes.bool,
  handleCommentBtn: PropTypes.func,
  review: PropTypes.object,
  review_info: PropTypes.object,
};

MixtureComponents.defaultProps = {
  components: [],
  canComment: false,
  handleCommentBtn: () => {},
  review: {},
  review_info: {},
};

export default MixtureComponents;
