/* eslint-disable react/forbid-prop-types */
import React from 'react';
import PropTypes from 'prop-types';
import {
  Alert,
  Modal,
  Button,
  OverlayTrigger,
  Tooltip,
  Form,
} from 'react-bootstrap';
import { cloneDeep, uniq, uniqueId } from 'lodash';
import RepositoryFetcher from 'src/repo/fetchers/RepositoryFetcher';
import UsersFetcher from 'src/fetchers/UsersFetcher';
import PublicFetcher from 'src/repo/fetchers/PublicFetcher';
import CollaboratorFetcher from 'src/repo/fetchers/CollaboratorFetcher';
import ReviewActions from 'src/repo/actions/ReviewActions';
import EmbargoActions from 'src/repo/actions/EmbargoActions';
import EmbargoFetcher from 'src/repo/fetchers/EmbargoFetcher';
import UserStore from 'src/stores/alt/stores/UserStore';
import RepoConst from 'src/repo/chemrepo/common/RepoConst';
import {
  AffiliationEditor,
  CollaboratorPicker,
  EmptyState,
  PersonRow,
  Section,
  affiliationFieldKeys,
  fitsOrg,
} from 'src/repo/chemrepo/common/RepoAuthorsParts';

// Field keys of the contributor's affiliation form carry this prefix, so they stay apart from
// those of the same person listed as an author.
const CONTRIBUTOR_PREFIX = 'contributor_';

// What every opening of the modal starts from.
const FRESH_COPY = {
  fields: {},
  openAffForms: {},
  profileLoading: {},
  profileNotes: {},
  selectedAuthor: null,
  selectedReviewer: null,
  behalfConfirmed: false,
  behalfError: false,
  error: null,
  saving: false,
  loadingOrcid: false,
  applyToBundle: false,
  applyContributorToBundle: false,
  applying: false,
  bundleResult: null,
};

const plural = (count, word) => `${count} ${word}${count === 1 ? '' : 's'}`;

// Ids are compared as numbers, the way the server stores them; a blob may hold one as text.
const sameId = (a, b) => Number(a) === Number(b);
const sameIds = (a, b) => a.length === b.length && a.every((id) => b.includes(id));

// An embargo's author list can name one person twice, once per set of affiliations, and an old
// blob may hold an author without an id. So each author row gets its own key, which addresses it
// in the modal and is left out of what is saved.
const withRowKey = (creator) => ({ ...creator, rowKey: uniqueId('author_') });
const withoutRowKey = ({ rowKey, ...person }) => person;

// The key of the person's form fields, open form and profile note.
const fieldKeyOf = (person, prefix) => (prefix === CONTRIBUTOR_PREFIX ? `${prefix}${person.id}` : person.rowKey);
const toOption = (collaborator) => ({ label: collaborator.name, value: collaborator.id, collaborator });

// `contributors` is a Hash in everything the app publishes; save_repo_authors also accepts an
// Array, which this modal neither shows nor edits.
const plainContributor = (taggData) => {
  const contributors = taggData?.contributors;
  if (!contributors || Array.isArray(contributors) || typeof contributors !== 'object') return null;
  return contributors;
};

// Every author and the contributor through `fn`.
const mapPeople = (taggData, fn) => {
  const next = { ...taggData, creators: taggData.creators.map(fn) };
  if (plainContributor(next)) next.contributors = fn(next.contributors);
  return next;
};

// The entry `person` stands for -- the contributor, or that author row -- through `fn`.
const updatePerson = (taggData, person, prefix, fn) => (prefix === CONTRIBUTOR_PREFIX
  ? { ...taggData, contributors: fn(taggData.contributors) }
  : { ...taggData, creators: taggData.creators.map((c) => (c.rowKey === person.rowKey ? fn(c) : c)) });

const findPerson = (taggData, person, prefix) => (prefix === CONTRIBUTOR_PREFIX
  ? plainContributor(taggData)
  : taggData.creators.find((c) => c.rowKey === person.rowKey));

// The labels of `entries` ({ id, label }) join the label map and the id list.
const withAffiliations = (taggData, entries) => ({
  ...taggData,
  affiliations: { ...taggData.affiliations, ...Object.fromEntries(entries.map((a) => [a.id, a.label])) },
  affiliation_ids: uniq([...(taggData.affiliation_ids || []), ...entries.map((a) => a.id)]),
});

// A profile's affiliations also bring their RORs.
const withProfileAffiliations = (taggData, profileAffs) => {
  const rors = { ...taggData.rors };
  profileAffs.forEach((a) => {
    if (a.ror_id) rors[a.id] = a.ror_id;
  });
  return { ...withAffiliations(taggData, profileAffs), rors };
};

// An ORCID iD belongs to the person, not to one of their roles, so every entry with their id
// takes it. `orcids` maps numeric user ids to iDs.
const withOrcids = (taggData, orcids) => mapPeople(taggData, (p) => {
  const orcid = orcids.get(Number(p.id));
  return orcid ? { ...p, ORCID: orcid } : p;
});

const profileNote = (hasAffiliations, affiliationsChanged, orcidChanged) => {
  if (!hasAffiliations) {
    return {
      variant: 'warning',
      text: orcidChanged
        ? 'The profile has no current affiliation, so only the ORCID iD was updated.'
        : 'The profile has no current affiliation, so nothing was changed.',
    };
  }
  const changed = [affiliationsChanged && 'affiliations', orcidChanged && 'ORCID iD'].filter(Boolean);
  return {
    variant: 'success',
    text: changed.length > 0
      ? `Updated the ${changed.join(' and ')} from the profile.`
      : 'Already the same as the profile.',
  };
};

// The fetchers this modal calls resolve to the server's JSON, or to { error } when the request
// failed, so each answer is checked for `error` only.
export default class RepoReviewAuthorsModal extends React.Component {
  constructor(props) {
    super(props);
    this.state = {
      ...FRESH_COPY,
      taggData: null,
      leaders: null,
      modalShow: false,
      collaborations: [],
      countries: [],
      organizations: [],
      departments: [],
    };
    this.bodyRef = React.createRef();
    // Bumped whenever the modal opens or has closed. An edit request answered after that belongs
    // to a copy that is gone (or was replaced by a fresh one), so its answer is dropped.
    this.session = 0;

    this.handleOpen = this.handleOpen.bind(this);
    this.handleClose = this.handleClose.bind(this);
    this.handleExited = this.handleExited.bind(this);
    this.handleInputChange = this.handleInputChange.bind(this);
    this.onAddNewAuthor = this.onAddNewAuthor.bind(this);
    this.onAddNewReviewer = this.onAddNewReviewer.bind(this);
    this.onSave = this.onSave.bind(this);
    this.loadOrcid = this.loadOrcid.bind(this);
    this.scrollToTop = this.scrollToTop.bind(this);
  }

  componentDidMount() {
    Promise.all([
      CollaboratorFetcher.fetchMyCollaborations(),
      PublicFetcher.fetchAllAffiliationData(),
    ]).then(([collaborationsResult, affiliationData]) => {
      const collaborations = collaborationsResult?.authors || [];

      const countries = (affiliationData?.countries || [])
        .filter((country) => country != null && country !== '')
        .map((country) => ({ label: country, value: country }));

      const organizationData = affiliationData?.organizations || {};
      const organizations = Object.keys(organizationData)
        .filter((org) => org != null && org !== '')
        .map((org) => ({
          label: org,
          value: org,
          ror_id: organizationData[org].ror_id,
          country: organizationData[org].country,
        }));

      const departments = [];
      Object.keys(organizationData).forEach((org) => {
        Object.keys(organizationData[org].departments || {}).forEach((dept) => {
          if (dept && dept.length > 1) {
            departments.push({ label: dept, value: dept, organization: org });
          }
        });
      });

      this.setState({
        collaborations, countries, organizations, departments,
      });
    }).catch((error) => {
      // eslint-disable-next-line no-console
      console.error('Error fetching affiliations data:', error);
      this.setState({
        collaborations: [],
        countries: [],
        organizations: [],
        departments: [
          { label: 'Institute of Organic Chemistry', value: 'Institute of Organic Chemistry' },
          { label: 'Department of Chemistry', value: 'Department of Chemistry' },
          { label: 'School of Science', value: 'School of Science' },
        ],
      });
    });
  }

  // The modal edits a copy, so closing it without saving leaves the page's data untouched. The
  // copy has a creators list, every author in it a row key, and every person an affiliationIds list.
  handleOpen() {
    this.session += 1;
    const { taggData, leaders } = this.props;
    const copy = cloneDeep(taggData || {});
    copy.creators = (copy.creators || []).map(withRowKey);

    this.setState({
      ...FRESH_COPY,
      modalShow: true,
      taggData: mapPeople(copy, (p) => ({ ...p, affiliationIds: p.affiliationIds || [] })),
      leaders: cloneDeep(leaders || []),
    });
  }

  // A save or bundle apply under way keeps the modal open, and its X, Escape and Cancel away: it
  // reports there what was done, or refused, and an answer must not land in a modal that was
  // closed or reopened meanwhile.
  handleClose() {
    if (this.isBusy()) return;
    this.setState({ modalShow: false });
  }

  // The copy is dropped only once the modal has faded out, so its content does not blank first.
  handleExited() {
    this.session += 1;
    this.setState({ taggData: null, leaders: null });
  }

  handleInputChange(field, ev) {
    const value = (ev && ev.value) || '';
    this.setState((prev) => {
      const fields = { ...prev.fields, [field]: value };
      // A department picked for another organization no longer fits once the organization changes.
      if (field.endsWith('@line_organization')) {
        const [, deptKey] = affiliationFieldKeys(field.split('@')[0]);
        const dept = fields[deptKey];
        if (dept && !prev.departments.some((d) => d.value === dept && fitsOrg(d, value))) {
          fields[deptKey] = '';
        }
      }
      return { fields };
    });
  }

  handleDeleteLeader(index) {
    this.setState((prev) => ({ leaders: prev.leaders.filter((_, i) => i !== index) }));
  }

  // A person listed twice stays an author while one of their rows is left.
  handleDeleteAuthor(author) {
    this.setState((prev) => {
      const creators = prev.taggData.creators.filter((c) => c.rowKey !== author.rowKey);
      const stillListed = creators.some((c) => sameId(c.id, author.id));
      const authorIds = prev.taggData.author_ids || [];
      return {
        taggData: {
          ...prev.taggData,
          creators,
          author_ids: stillListed ? authorIds : authorIds.filter((id) => !sameId(id, author.id)),
        },
      };
    });
  }

  handleToggleAffForm(key, open) {
    this.setState((prev) => ({ openAffForms: { ...prev.openAffForms, [key]: open } }));
  }

  // Whether an answer to a request sent in `session` still belongs to the open copy.
  isCurrent(session) {
    return session === this.session;
  }

  isBusy() {
    const { saving, applying } = this.state;
    return saving || applying;
  }

  onAddNewAuthor() {
    const { selectedAuthor: { collaborator } } = this.state;
    const current = collaborator.current_affiliations || [];
    const labels = current.map((ca) => ({
      id: ca.id,
      label: [ca.department, ca.organization, ca.country].join(', '),
    }));

    this.setState((prev) => {
      const taggData = withAffiliations(prev.taggData, labels);
      taggData.creators = [
        ...taggData.creators,
        withRowKey({
          id: collaborator.id,
          familyName: collaborator.last_name,
          givenName: collaborator.first_name,
          name: collaborator.name,
          ORCID: collaborator.orcid,
          affiliationIds: labels.map((a) => a.id),
        }),
      ];
      taggData.author_ids = [...(taggData.author_ids || []), collaborator.id];
      return { taggData, selectedAuthor: null };
    });
  }

  onAddNewReviewer() {
    const { selectedReviewer: { collaborator } } = this.state;
    this.setState((prev) => ({
      leaders: [...prev.leaders, { id: collaborator.id, name: collaborator.name }],
      selectedReviewer: null,
    }));
  }

  // Authors and the contributor share this; `prefix` tells which one `person` is.
  onAddAff(person, prefix) {
    const { fields } = this.state;
    const key = fieldKeyOf(person, prefix);
    const [orgKey, deptKey, countryKey] = affiliationFieldKeys(key);
    const params = {
      department: fields[deptKey],
      organization: fields[orgKey],
      country: fields[countryKey],
    };

    const { session } = this;
    UsersFetcher.findAndCreateAff(params).then((result) => {
      if (!this.isCurrent(session)) return;
      if (result.error) {
        this.showError(result.error);
        return;
      }
      const withAff = (p) => (p.affiliationIds.includes(result.id)
        ? p
        : { ...p, affiliationIds: [...p.affiliationIds, result.id] });

      this.setState((prev) => ({
        taggData: updatePerson(
          withAffiliations(prev.taggData, [{ id: result.id, label: result.aff_output }]),
          person,
          prefix,
          withAff,
        ),
        fields: {
          ...prev.fields, [orgKey]: '', [deptKey]: '', [countryKey]: '',
        },
        openAffForms: { ...prev.openAffForms, [key]: false },
        profileNotes: { ...prev.profileNotes, [key]: null },
      }));
    });
  }

  onDeleteAff(person, aid, prefix) {
    const key = fieldKeyOf(person, prefix);
    const without = (p) => ({ ...p, affiliationIds: p.affiliationIds.filter((id) => id !== aid) });
    this.setState((prev) => ({
      taggData: updatePerson(prev.taggData, person, prefix, without),
      profileNotes: { ...prev.profileNotes, [key]: null },
    }));
  }

  // Replaces the person's affiliations on this submission with the current ones in their profile,
  // and their ORCID iD with the profile's, as a new submission would take them. A profile without
  // any affiliation, or without an ORCID iD, leaves that part as it is. Nothing is stored before
  // Save.
  onUseProfileAffs(person, prefix) {
    const key = fieldKeyOf(person, prefix);
    const settle = (prev, note) => ({
      profileLoading: { ...prev.profileLoading, [key]: false },
      profileNotes: { ...prev.profileNotes, [key]: note },
    });

    this.setState((prev) => ({
      profileLoading: { ...prev.profileLoading, [key]: true },
      profileNotes: { ...prev.profileNotes, [key]: null },
    }));
    const { session } = this;
    CollaboratorFetcher.loadProfileAffiliations({ ids: [person.id] }).then((result) => {
      if (!this.isCurrent(session)) return;
      // An id the endpoint has no profile for -- not a Person or Collaborator, gone, or not one the
      // user may look up -- is left out of the answer.
      const entry = (result.affiliations || []).find((e) => sameId(e.id, person.id));
      this.setState((prev) => {
        const current = findPerson(prev.taggData, person, prefix);
        // The author was removed while the profile loaded.
        if (!current) return settle(prev, null);
        if (result.error) return settle(prev, { variant: 'danger', text: result.error });
        if (!entry) {
          return settle(prev, {
            variant: 'warning',
            text: 'No profile was found for this person, so nothing was changed.',
          });
        }

        const profileAffs = entry.affiliations;
        const ids = profileAffs.map((a) => a.id);
        const hasAffiliations = ids.length > 0;
        const affiliationsChanged = hasAffiliations && !sameIds(ids, current.affiliationIds);
        const orcidChanged = !!entry.orcid && entry.orcid !== current.ORCID;
        let { taggData } = prev;
        if (hasAffiliations) {
          taggData = updatePerson(
            withProfileAffiliations(taggData, profileAffs),
            person,
            prefix,
            (p) => ({ ...p, affiliationIds: ids }),
          );
        }
        if (orcidChanged) taggData = withOrcids(taggData, new Map([[Number(person.id), entry.orcid]]));

        return {
          taggData,
          openAffForms: hasAffiliations ? { ...prev.openAffForms, [key]: false } : prev.openAffForms,
          ...settle(prev, profileNote(hasAffiliations, affiliationsChanged, orcidChanged)),
        };
      });
    });
  }

  onSave() {
    const {
      taggData, leaders, collaborations, behalfConfirmed,
    } = this.state;
    const { elementId, elementType } = this.elementRef();

    if (taggData.creators.length > 0 && !behalfConfirmed) {
      this.setState({ behalfError: true });
      return;
    }

    const accountless = collaborations.filter(
      ({ id, type }) => type === 'Collaborator' && leaders.some((leader) => leader.id === id)
    );
    if (accountless.length > 0) {
      this.showError(
        `Collaborators without an account cannot be group lead reviewers: ${accountless.map((c) => c.name).join(', ')}.`
      );
      return;
    }

    // The affiliation labels travel with each person into the DataCite document, so they are
    // rebuilt from the ids that are being saved.
    const labels = taggData.affiliations || {};
    const payload = mapPeople(taggData, (p) => ({
      ...withoutRowKey(p),
      affiliations: p.affiliationIds.map((aid) => labels[aid]),
    }));
    // Taken now: the save answers after the state may have moved on.
    const bundle = this.shouldApplyToBundle() ? this.bundlePayload() : null;

    // A report of an earlier bundle apply no longer describes what is being saved.
    this.setState({ saving: true, error: null, bundleResult: null });
    RepositoryFetcher.saveRepoAuthors({
      taggData: payload,
      leaders,
      elementId,
      elementType,
    }).then((result) => {
      this.setState({ saving: false });
      if (result.error) {
        this.showError(result.error);
        return;
      }
      // The bundle pass rewrites the submissions and refreshes the collection metadata itself,
      // so it runs last and keeps the modal open to report what it did.
      if (bundle) {
        this.applyBundleAuthors(elementId, bundle);
        return;
      }
      if (elementType === 'Reaction') {
        ReviewActions.displayReviewReaction(elementId);
      } else if (elementType === 'Sample') {
        ReviewActions.displayReviewSample(elementId);
      } else if (elementType === 'Collection') {
        EmbargoActions.getEmbargoElements(elementId);
      }
      this.setState({ modalShow: false });
    });
  }

  // The bundle's author list is only a derived union of its submissions' lists
  // (EmbargoCol#refresh_embargo_metadata), so the collection-level save above is undone by the
  // next refresh. Checking the box writes the list to every submission instead, which is what
  // makes an added -- or removed -- author stick. The contributor is kept per submission the
  // same way. Its own box never changes who it is: it applies the affiliations shown here to every
  // submission with this contributor, and one deposited by someone else keeps its own.
  shouldApplyToBundle() {
    const { applyToBundle } = this.state;
    return (
      this.canOfferBundleApply()
      && (applyToBundle || this.shouldApplyContributorToBundle())
    );
  }

  shouldApplyContributorToBundle() {
    const { applyContributorToBundle } = this.state;
    return applyContributorToBundle && this.canApplyContributorToBundle();
  }

  // The contributor shown can be another submitter of the bundle, whose affiliations only a
  // reviewer may change; the server refuses the rest (authorize_bundle_contributor!).
  canApplyContributorToBundle() {
    const contributor = this.bundleContributor();
    if (contributor == null) return false;
    const { currentUser } = UserStore.getState();
    return !!currentUser?.is_reviewer || contributor.id === currentUser?.id;
  }

  // The contributor shown in the modal, or null when there is none to apply.
  bundleContributor() {
    const { taggData } = this.state;
    const contributor = plainContributor(taggData);
    if (!contributor || contributor.id == null) return null;
    return contributor;
  }

  canOfferBundleApply() {
    const { isEmbargo, canApplyToBundle, bundleTotal } = this.props;
    return isEmbargo && canApplyToBundle && bundleTotal > 0;
  }

  // Only ids are sent: the server rebuilds the names, ORCIDs and affiliation labels from the user
  // and affiliation rows, so nothing a stale browser copy holds reaches a DataCite document.
  // A half left undefined is not sent, and stays as it is on every submission.
  bundlePayload() {
    const { taggData, applyToBundle } = this.state;
    const idsOnly = (p) => ({ id: p.id, affiliationIds: p.affiliationIds });
    return {
      creators: applyToBundle ? taggData.creators.map(idsOnly) : undefined,
      contributor: this.shouldApplyContributorToBundle() ? idsOnly(this.bundleContributor()) : undefined,
    };
  }

  applyBundleAuthors(collectionId, payload) {
    const { onBundleApplied } = this.props;
    this.setState({ applying: true, bundleResult: null });
    EmbargoFetcher.applyBundleAuthors(collectionId, payload).then((result) => {
      this.setState({ applying: false, bundleResult: result }, this.scrollToTop);
      if (result.error) return;
      if (onBundleApplied) onBundleApplied();
      else EmbargoActions.getEmbargoElements(collectionId);
    });
  }

  loadOrcid() {
    const { taggData } = this.state;
    const ids = [plainContributor(taggData)?.id, ...taggData.creators.map((c) => c.id)]
      .filter((id) => id != null);

    this.setState({ loadingOrcid: true });
    const { session } = this;
    CollaboratorFetcher.loadOrcidByUserId({ ids }).then((result) => {
      if (!this.isCurrent(session)) return;
      if (result.error) {
        this.setState({ loadingOrcid: false });
        this.showError(result.error);
        return;
      }
      const orcids = new Map((result.orcids || []).map((o) => [Number(o.id), o.orcid]));
      this.setState((prev) => ({ taggData: withOrcids(prev.taggData, orcids), loadingOrcid: false }));
    });
  }

  showError(error) {
    this.setState({ error }, this.scrollToTop);
  }

  // Messages are shown above the lists, which may have been scrolled out of view.
  scrollToTop() {
    const body = this.bodyRef.current;
    if (body && body.scrollTo) body.scrollTo({ top: 0, behavior: 'smooth' });
  }

  elementRef() {
    const { element } = this.props;
    return {
      elementId: element.element_id || element.id,
      elementType: element.element_type || element.elementType,
    };
  }

  subtitle() {
    const { isEmbargo, bundleTotal } = this.props;
    const { taggData } = this.state;
    const { elementId, elementType } = this.elementRef();
    if (isEmbargo) {
      const label = taggData.label || `Embargo_${elementId}`;
      return bundleTotal > 0 ? `${label} · ${plural(bundleTotal, 'submission')}` : label;
    }
    return elementType ? `${elementType} submission` : '';
  }

  // load_affiliations answers a reviewer for anyone, anyone else only for their own profile and
  // those of their collaborators.
  canUseProfile(person) {
    if (person.id == null) return false;
    const { currentUser } = UserStore.getState();
    if (currentUser?.is_reviewer) return true;
    const { collaborations } = this.state;
    return sameId(person.id, currentUser?.id) || collaborations.some((c) => sameId(c.id, person.id));
  }

  renderAffiliations(person, prefix) {
    const {
      taggData, fields, countries, organizations, departments, openAffForms, profileLoading,
      profileNotes,
    } = this.state;
    const key = fieldKeyOf(person, prefix);
    // A person without any affiliation gets the form right away.
    const formOpen = openAffForms[key] ?? person.affiliationIds.length === 0;

    return (
      <AffiliationEditor
        person={person}
        fieldKey={key}
        affiliations={taggData.affiliations || {}}
        rors={taggData.rors || {}}
        fields={fields}
        countries={countries}
        organizations={organizations}
        departments={departments}
        formOpen={formOpen}
        onToggleForm={(open) => this.handleToggleAffForm(key, open)}
        onAdd={() => this.onAddAff(person, prefix)}
        onDelete={(aid) => this.onDeleteAff(person, aid, prefix)}
        onInputChange={this.handleInputChange}
        onUseProfile={this.canUseProfile(person) ? () => this.onUseProfileAffs(person, prefix) : null}
        profileLoading={!!profileLoading[key]}
        profileNote={profileNotes[key] || null}
      />
    );
  }

  renderContributor() {
    const { taggData } = this.state;
    const contributor = plainContributor(taggData);
    if (!contributor || (contributor.id == null && !contributor.name)) return null;

    return (
      <Section id="repo-authors-contributor-title" icon="fa-user-circle-o" title="Contributor">
        <PersonRow name={contributor.name} orcid={contributor.ORCID}>
          {this.renderAffiliations(contributor, CONTRIBUTOR_PREFIX)}
        </PersonRow>
      </Section>
    );
  }

  renderAuthors() {
    const {
      taggData, collaborations, selectedAuthor, loadingOrcid,
    } = this.state;
    const { creators } = taggData;
    const contributorId = plainContributor(taggData)?.id;
    const taken = new Set([...creators.map((c) => c.id), ...(taggData.author_ids || [])]);
    const options = collaborations.filter(({ id }) => !taken.has(id)).map(toOption);

    const refreshOrcid = (
      <Button variant="light" size="sm" onClick={this.loadOrcid} disabled={loadingOrcid}>
        <i className={`fa fa-refresh me-1${loadingOrcid ? ' fa-spin' : ''}`} aria-hidden="true" />
        Refresh ORCID iDs
      </Button>
    );

    return (
      <Section
        id="repo-authors-authors-title"
        icon="fa-users"
        title="Authors"
        count={creators.length}
        actions={refreshOrcid}
      >
        <CollaboratorPicker
          inputId="repo-authors-add-author"
          options={options}
          value={selectedAuthor}
          onChange={(option) => this.setState({ selectedAuthor: option })}
          onAdd={this.onAddNewAuthor}
          addLabel="Add author"
        />
        {creators.length > 0 ? creators.map((creator) => (
          <PersonRow
            key={creator.rowKey}
            name={creator.name}
            orcid={creator.ORCID}
            tag={creator.id != null && creator.id === contributorId ? 'Contributor' : null}
            onRemove={() => this.handleDeleteAuthor(creator)}
            removeLabel={`Remove ${creator.name} from the authors`}
          >
            {this.renderAffiliations(creator, '')}
          </PersonRow>
        )) : (
          <EmptyState>No authors yet. Add one from your collaborators above.</EmptyState>
        )}
      </Section>
    );
  }

  renderLeaders() {
    const { isEmbargo } = this.props;
    if (isEmbargo) return null;

    const { leaders, collaborations, selectedReviewer } = this.state;
    // Only collaborators with an account can review; onSave refuses the rest.
    const options = collaborations
      .filter(({ id, type }) => type !== 'Collaborator' && !leaders.some((l) => l.id === id))
      .map(toOption);

    return (
      <Section
        id="repo-authors-reviewers-title"
        icon="fa-gavel"
        title="Group leads & additional reviewers"
        count={leaders.length}
      >
        <CollaboratorPicker
          inputId="repo-authors-add-reviewer"
          options={options}
          value={selectedReviewer}
          onChange={(option) => this.setState({ selectedReviewer: option })}
          onAdd={this.onAddNewReviewer}
          addLabel="Add reviewer"
          hint="Only collaborators with a Chemotion account can be added as reviewers."
        />
        {leaders.length > 0 ? leaders.map((leader, index) => (
          <PersonRow
            key={`leader_${leader.id}`}
            name={leader.name}
            onRemove={() => this.handleDeleteLeader(index)}
            removeLabel={`Remove ${leader.name} from the reviewers`}
          />
        )) : (
          <EmptyState>No additional reviewers assigned.</EmptyState>
        )}
      </Section>
    );
  }

  renderBehalfAsAuthor() {
    const { taggData, behalfConfirmed, behalfError } = this.state;
    const authorCount = taggData.creators.length;
    if (authorCount === 0) return null;

    return (
      <Form.Check
        type="checkbox"
        id="behalf-checkbox"
        checked={behalfConfirmed}
        isInvalid={behalfError && !behalfConfirmed}
        feedback="Please confirm this before saving."
        feedbackType="invalid"
        onChange={(ev) => this.setState({ behalfConfirmed: ev.target.checked, behalfError: false })}
        label={`I am contributing on behalf of the author${authorCount === 1 ? '' : 's'}`}
      />
    );
  }

  renderApplyToBundle() {
    const { bundleTotal } = this.props;
    const { applyToBundle } = this.state;
    if (!this.canOfferBundleApply()) return null;

    const contributorLocked = !this.canApplyContributorToBundle();
    const othersContributor = contributorLocked && this.bundleContributor() != null;
    return (
      <fieldset className="repo-authors-bundle">
        <legend>{`Apply to all ${plural(bundleTotal, 'submission')} in this embargo`}</legend>
        <Form.Check
          type="checkbox"
          id="apply-to-bundle-checkbox"
          checked={applyToBundle}
          onChange={(ev) => this.setState({ applyToBundle: ev.target.checked })}
          label="Replace their author list"
        />
        <Form.Check
          type="checkbox"
          id="apply-contributor-to-bundle-checkbox"
          checked={this.shouldApplyContributorToBundle()}
          disabled={contributorLocked}
          onChange={(ev) => this.setState({ applyContributorToBundle: ev.target.checked })}
          label="Replace the contributor's affiliations"
        />
        {othersContributor && (
          <div className="repo-authors-bundle__note">
            Only a reviewer can change the affiliations of another contributor.
          </div>
        )}
      </fieldset>
    );
  }

  renderMessages() {
    const { error, bundleResult } = this.state;
    return (
      <>
        {error && (
          <Alert variant="danger" className="mb-0" dismissible onClose={() => this.setState({ error: null })}>
            {error}
          </Alert>
        )}
        {bundleResult && this.renderBundleResult()}
      </>
    );
  }

  renderBundleResult() {
    const { bundleResult } = this.state;
    if (bundleResult.error) {
      return <Alert variant="danger" className="mb-0">{bundleResult.error}</Alert>;
    }

    const skipped = bundleResult.skipped || [];
    const keptContributor = bundleResult.kept_contributor || [];
    const warn = skipped.length > 0 || keptContributor.length > 0;
    return (
      <Alert variant={warn ? 'warning' : 'success'} className="mb-0">
        <div>{bundleResult.message}</div>
        {skipped.length > 0 && (
          <div className="mt-2 small">
            Left untouched because their DOI metadata is already being registered:
            <ul className="mb-0">
              {skipped.map((el) => (
                <li key={`skipped_${el.type}_${el.id}`}>
                  {el.type} {el.title || el.id} ({el.state})
                </li>
              ))}
            </ul>
          </div>
        )}
        {keptContributor.length > 0 && (
          <div className="mt-2 small">
            Their contributor is not the one shown here, so it was left as is:
            <ul className="mb-0">
              {keptContributor.map((el) => (
                <li key={`kept_${el.type}_${el.id}`}>
                  {el.type} {el.title || el.id}
                </li>
              ))}
            </ul>
          </div>
        )}
      </Alert>
    );
  }

  renderButton() {
    const { disabled, isEmbargo, compact } = this.props;

    let btn = (
      <Button variant="light" size="xsm" onClick={this.handleOpen}>
        <i className="fa fa-users" />
        {!compact && <>&nbsp;Authors & Reviewers</>}
      </Button>
    );
    if (isEmbargo || disabled === true) {
      btn = (
        <Button disabled={disabled} size="sm" variant="light" onClick={this.handleOpen}>
          <i className="fa fa-users" aria-hidden="true" />
          {!compact && ' Authors & Reviewers'}
        </Button>
      );
    }
    return (
      <OverlayTrigger
        placement="top"
        overlay={<Tooltip id="tt_metadata">Add/Remove Authors & Reviewers</Tooltip>}
      >
        {btn}
      </OverlayTrigger>
    );
  }

  renderFooter() {
    const { bundleResult } = this.state;
    const busy = this.isBusy();
    // Once the bundle pass went through, everything shown is saved and there is nothing to cancel.
    const done = bundleResult && !bundleResult.error;

    return (
      <Modal.Footer className="repo-authors-footer">
        <div className="repo-authors-footer__options">
          {this.renderBehalfAsAuthor()}
          {this.renderApplyToBundle()}
        </div>
        <div className="repo-authors-footer__actions">
          <Button variant="light" disabled={busy} onClick={this.handleClose}>
            {done ? 'Close' : 'Cancel'}
          </Button>
          <Button variant="primary" disabled={busy} onClick={this.onSave}>
            {busy && <i className="fa fa-spinner fa-spin me-1" aria-hidden="true" />}
            {busy ? 'Saving…' : 'Save changes'}
          </Button>
        </div>
      </Modal.Footer>
    );
  }

  render() {
    const { modalShow, taggData } = this.state;
    const { currentUser } = UserStore.getState();
    if (currentUser?.type === RepoConst.U_TYPE.ANONYMOUS) {
      return '';
    }

    const busy = this.isBusy();
    const subtitle = taggData ? this.subtitle() : '';

    return (
      <>
        {this.renderButton()}
        <Modal
          show={modalShow}
          onHide={this.handleClose}
          onExited={this.handleExited}
          className="repo-authors-modal"
          size="xl"
          centered
          scrollable
          backdrop="static"
          keyboard={!busy}
          aria-labelledby="repo-authors-modal-title"
        >
          <Modal.Header closeButton={!busy}>
            <div className="repo-authors-modal__heading">
              <Modal.Title id="repo-authors-modal-title">
                <i className="fa fa-users me-2" aria-hidden="true" />
                Authors & Reviewers
              </Modal.Title>
              {subtitle && <div className="repo-authors-modal__subtitle">{subtitle}</div>}
            </div>
          </Modal.Header>
          {taggData && (
            <>
              <Modal.Body ref={this.bodyRef}>
                {this.renderMessages()}
                {this.renderContributor()}
                {this.renderAuthors()}
                {this.renderLeaders()}
              </Modal.Body>
              {this.renderFooter()}
            </>
          )}
        </Modal>
      </>
    );
  }
}

RepoReviewAuthorsModal.propTypes = {
  element: PropTypes.object,
  leaders: PropTypes.array,
  disabled: PropTypes.bool,
  isEmbargo: PropTypes.bool,
  taggData: PropTypes.object,
  compact: PropTypes.bool,
  // Embargo only: how many submissions the bundle holds, whether this user may rewrite them,
  // and what to refresh once they have been.
  bundleTotal: PropTypes.number,
  canApplyToBundle: PropTypes.bool,
  onBundleApplied: PropTypes.func,
};

RepoReviewAuthorsModal.defaultProps = {
  element: {},
  taggData: {},
  leaders: [],
  isEmbargo: false,
  disabled: false,
  compact: false,
  bundleTotal: 0,
  canApplyToBundle: false,
  onBundleApplied: null,
};
