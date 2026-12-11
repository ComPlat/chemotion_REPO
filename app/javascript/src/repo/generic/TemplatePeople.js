import React from 'react';
import PropTypes from 'prop-types';
import { Button, ButtonGroup } from 'react-bootstrap';
import { OrcidIcon, RorLink } from 'src/repo/repoHome/common/people';

// Read-only rendering of the people on a template DOI — the DataCite creators
// and the "Researcher" contributor. Shared by the Template Hub finder and the
// hub grid's metadata modal so both show a person the same way: ORCID iD,
// name, affiliation, ROR. Authors and the contributor are the same shape even
// though they are edited apart (the contributor need not be an author).

// Published metadata has been written with camelCase keys since the DOI editor
// was introduced; the snake_case fallbacks cover entries written by hand.
export const personName = (person) => {
  if (!person) return '';
  const given = person.givenName || person.given_name || '';
  const family = person.familyName || person.family_name || '';
  return `${given} ${family}`.trim();
};

export const hasPerson = (person) => personName(person) !== '';

// An ORCID iD, shown as the ORCID mark linking to the record, followed by the
// iD itself. The mark alone is the repo's idiom for a name; in a table the
// number is what identifies the row, so both are shown.
export const OrcidCell = ({ orcid }) => {
  if (!orcid) return null;

  return (
    <span className="text-nowrap">
      <OrcidIcon orcid={orcid} />
      {` ${orcid}`}
    </span>
  );
};

OrcidCell.propTypes = { orcid: PropTypes.string };
OrcidCell.defaultProps = { orcid: '' };

// An affiliation followed by the ROR mark linking to the organisation's record.
// The ROR is the organisation's identifier, so it sits with the name it
// identifies rather than in a column of its own.
export const AffiliationCell = ({ affiliation, rorId }) => (
  <span>
    {affiliation || ''}
    {rorId ? <RorLink rorId={rorId} /> : null}
  </span>
);

AffiliationCell.propTypes = {
  affiliation: PropTypes.string,
  rorId: PropTypes.string,
};

AffiliationCell.defaultProps = { affiliation: '', rorId: '' };

// Moves a row up or down its table. Author and contributor order is published
// order — DataCite keeps creators and contributors in the sequence given — so
// it is worth being able to set.
export const ReorderButtons = ({
  index, count, label, disabled, onMove,
}) => (
  <ButtonGroup size="sm">
    <Button
      variant="outline-secondary"
      disabled={disabled || index === 0}
      title={`Move this ${label} up`}
      onClick={() => onMove(index, index - 1)}
    >
      <i className="fa fa-arrow-up" />
    </Button>
    <Button
      variant="outline-secondary"
      disabled={disabled || index === count - 1}
      title={`Move this ${label} down`}
      onClick={() => onMove(index, index + 1)}
    >
      <i className="fa fa-arrow-down" />
    </Button>
  </ButtonGroup>
);

ReorderButtons.propTypes = {
  index: PropTypes.number.isRequired,
  count: PropTypes.number.isRequired,
  label: PropTypes.string.isRequired,
  disabled: PropTypes.bool,
  onMove: PropTypes.func.isRequired,
};

ReorderButtons.defaultProps = { disabled: false };

// The contributors of a publication, however it was stored. Contributors are a
// list, but templates and DOI snapshots written before that carry a single
// `contributor` — those are read as a one-entry list.
export const contributorsOf = (publication) => {
  const pub = publication || {};
  const list = Array.isArray(pub.contributors) ? pub.contributors : [pub.contributor];
  return list.filter(hasPerson);
};

// One person: the ORCID iD links the name, the ROR links the affiliation, and
// anything absent simply leaves that part out.
export const PersonLine = ({ person }) => {
  const name = personName(person);
  if (!name) return null;

  const affiliation = person.affiliation || '';
  const rorId = person.ror_id || person.rorId || '';

  return (
    <span>
      <OrcidIcon orcid={person.orcid || null} />
      {name}
      {affiliation ? <span className="text-muted">{`, ${affiliation}`}</span> : null}
      {rorId ? <RorLink rorId={rorId} /> : null}
    </span>
  );
};

PersonLine.propTypes = {
  // eslint-disable-next-line react/forbid-prop-types
  person: PropTypes.object,
};

PersonLine.defaultProps = { person: null };

// A list of people, one per line — names run long once the affiliation is on
// them, so they are not comma-joined. `withRole` appends each person's DataCite
// contributorType, which only contributors carry.
export const PersonList = ({ people, withRole }) => {
  const named = (people || []).filter(hasPerson);
  if (!named.length) return null;

  return (
    <ul className="list-unstyled mb-0">
      {named.map((person, idx) => (
        // eslint-disable-next-line react/no-array-index-key
        <li key={`person-${idx}-${personName(person)}`}>
          <PersonLine person={person} />
          {withRole && person.contributorType ? (
            <span className="text-muted">{` (${person.contributorType})`}</span>
          ) : null}
        </li>
      ))}
    </ul>
  );
};

PersonList.propTypes = {
  people: PropTypes.arrayOf(PropTypes.object),
  withRole: PropTypes.bool,
};

PersonList.defaultProps = { people: [], withRole: false };
