import expect from 'expect';
import sinon from 'sinon';
import React from 'react';
import ReactDOM from 'react-dom';
import { act } from 'react-dom/test-utils';
import RepoReviewAuthorsModal from 'src/repo/chemrepo/common/RepoReviewAuthorsModal';
import CollaboratorFetcher from 'src/repo/fetchers/CollaboratorFetcher';
import PublicFetcher from 'src/repo/fetchers/PublicFetcher';
import RepositoryFetcher from 'src/repo/fetchers/RepositoryFetcher';
import EmbargoFetcher from 'src/repo/fetchers/EmbargoFetcher';
import UsersFetcher from 'src/fetchers/UsersFetcher';
import ReviewActions from 'src/repo/actions/ReviewActions';
import EmbargoActions from 'src/repo/actions/EmbargoActions';
import UserStore from 'src/stores/alt/stores/UserStore';

// Let the fetch promise chains settle.
const flush = () => new Promise((resolve) => { setTimeout(resolve, 0); });

const deferred = () => {
  let resolve;
  const promise = new Promise((r) => { resolve = r; });
  return { promise, resolve };
};

const taggData = () => ({
  label: 'AB_2026-11-26',
  affiliations: { 1: 'Dept A, Org A, Germany', 2: 'Dept B, Org B, France' },
  affiliation_ids: [1, 2],
  contributors: { id: 5, name: 'Con Tributor', ORCID: '0000-0001-0000-0005', affiliationIds: [1] },
  creators: [
    { id: 5, name: 'Con Tributor', ORCID: '0000-0001-0000-0005', affiliationIds: [1] },
    { id: 6, name: 'Au Thor', affiliationIds: [2] },
  ],
  author_ids: [5, 6],
});

const reviewProps = () => ({
  element: { id: 42, elementType: 'Reaction' },
  leaders: [{ id: 9, name: 'Group Lead' }],
  taggData: taggData(),
});

const embargoProps = () => ({
  element: { element_id: 77, element_type: 'Collection' },
  isEmbargo: true,
  bundleTotal: 3,
  canApplyToBundle: true,
  onBundleApplied: sinon.spy(),
  taggData: taggData(),
});

describe('RepoReviewAuthorsModal', () => {
  let container;
  let modal;
  let currentUser;

  const render = (props) => {
    act(() => {
      ReactDOM.render(
        <RepoReviewAuthorsModal ref={(m) => { modal = m; }} {...props} />,
        container,
      );
    });
  };
  const open = () => act(() => { modal.handleOpen(); });
  // Close, then the end of the fade-out.
  const closeFully = () => act(() => {
    modal.handleClose();
    modal.handleExited();
  });
  const set = (state) => act(() => { modal.setState(state); });
  const creator = (id) => modal.state.taggData.creators.find((c) => c.id === id);
  const noteFor = (id) => modal.state.profileNotes[creator(id).rowKey];

  beforeEach(() => {
    container = document.createElement('div');
    document.body.appendChild(container);
    currentUser = { id: 5, type: 'Person', is_reviewer: true };
    sinon.stub(UserStore, 'getState').callsFake(() => ({ currentUser }));
    sinon.stub(CollaboratorFetcher, 'fetchMyCollaborations').resolves({ authors: [] });
    sinon.stub(PublicFetcher, 'fetchAllAffiliationData').resolves({ countries: [], organizations: {} });
    sinon.stub(RepositoryFetcher, 'saveRepoAuthors').resolves({});
    sinon.stub(EmbargoFetcher, 'applyBundleAuthors').resolves({ message: 'done', updated: [] });
    sinon.stub(ReviewActions, 'displayReviewReaction');
    sinon.stub(EmbargoActions, 'getEmbargoElements');
  });

  afterEach(() => {
    ReactDOM.unmountComponentAtNode(container);
    container.remove();
    sinon.restore();
  });

  describe('saving', () => {
    it('sends the edited copy, with each affiliation label rebuilt from its id', async () => {
      const props = reviewProps();
      render(props);
      open();
      set({ behalfConfirmed: true });

      await act(async () => { modal.onSave(); await flush(); });

      const [args] = RepositoryFetcher.saveRepoAuthors.firstCall.args;
      expect(args).toMatchObject({ elementId: 42, elementType: 'Reaction', leaders: [{ id: 9, name: 'Group Lead' }] });
      expect(args.taggData.creators.map((c) => c.affiliations)).toEqual([
        ['Dept A, Org A, Germany'], ['Dept B, Org B, France'],
      ]);
      expect(args.taggData.contributors.affiliations).toEqual(['Dept A, Org A, Germany']);
      expect(props.taggData.creators[0].affiliations).toBeUndefined();
      expect(ReviewActions.displayReviewReaction.calledWith(42)).toBe(true);
    });

    it('asks for the behalf confirmation instead of saving', () => {
      render(reviewProps());
      open();

      act(() => { modal.onSave(); });

      expect(modal.state.behalfError).toBe(true);
      expect(RepositoryFetcher.saveRepoAuthors.called).toBe(false);
    });
  });

  describe('applying to the embargo bundle', () => {
    const save = async () => {
      set({ behalfConfirmed: true });
      await act(async () => { modal.onSave(); await flush(); });
    };

    it('sends only the author list when only that box is ticked', async () => {
      render(embargoProps());
      open();
      set({ applyToBundle: true });

      await save();

      expect(EmbargoFetcher.applyBundleAuthors.firstCall.args).toEqual([77, {
        creators: [{ id: 5, affiliationIds: [1] }, { id: 6, affiliationIds: [2] }],
        contributor: undefined,
      }]);
    });

    it("sends only the contributor's affiliations when only that box is ticked", async () => {
      render(embargoProps());
      open();
      set({ applyContributorToBundle: true });

      await save();

      expect(EmbargoFetcher.applyBundleAuthors.firstCall.args).toEqual([77, {
        creators: undefined,
        contributor: { id: 5, affiliationIds: [1] },
      }]);
    });

    it("leaves another contributor's affiliations to a reviewer", async () => {
      currentUser = { id: 8, type: 'Person', is_reviewer: false };
      render(embargoProps());
      open();
      set({ applyContributorToBundle: true });

      await save();

      expect(RepositoryFetcher.saveRepoAuthors.called).toBe(true);
      expect(EmbargoFetcher.applyBundleAuthors.called).toBe(false);
    });

    it('offers no way to close it while saving', async () => {
      const saved = deferred();
      RepositoryFetcher.saveRepoAuthors.returns(saved.promise);
      const closeButton = () => document.querySelector('.repo-authors-modal .btn-close');
      render(reviewProps());
      open();
      set({ behalfConfirmed: true });
      expect(closeButton()).not.toBe(null);

      act(() => { modal.onSave(); });

      expect(closeButton()).toBe(null);
      await act(async () => { saved.resolve({ error: 'refused' }); await flush(); });
      expect(closeButton()).not.toBe(null);
    });

    it('drops the report of an earlier apply when saving again', async () => {
      render(embargoProps());
      open();
      set({ applyToBundle: true });
      await save();
      expect(modal.state.bundleResult).toEqual({ message: 'done', updated: [] });

      RepositoryFetcher.saveRepoAuthors.resolves({ error: 'refused' });
      await act(async () => { modal.onSave(); await flush(); });

      expect(modal.state.bundleResult).toBe(null);
      const cancel = Array.from(document.querySelectorAll('.repo-authors-footer button'))
        .map((button) => button.textContent);
      expect(cancel).toContain('Cancel');
    });

    // It reports what it did, and a refusal, in the modal; closing it would hide both.
    it('stays open until the save and the bundle apply are done', async () => {
      const saved = deferred();
      const applied = deferred();
      RepositoryFetcher.saveRepoAuthors.returns(saved.promise);
      EmbargoFetcher.applyBundleAuthors.returns(applied.promise);
      render(embargoProps());
      open();
      set({ applyToBundle: true, behalfConfirmed: true });

      act(() => { modal.onSave(); });
      act(() => { modal.handleClose(); });
      await act(async () => { saved.resolve({}); await flush(); });
      act(() => { modal.handleClose(); });

      expect(modal.state.modalShow).toBe(true);
      expect(EmbargoFetcher.applyBundleAuthors.firstCall.args[1].creators).toEqual([
        { id: 5, affiliationIds: [1] }, { id: 6, affiliationIds: [2] },
      ]);

      await act(async () => { applied.resolve({ message: 'done', updated: [] }); await flush(); });
      act(() => { modal.handleClose(); });

      expect(modal.state.modalShow).toBe(false);
    });
  });

  describe('a response that arrives after the modal closed', () => {
    it('drops an added affiliation', async () => {
      const pending = deferred();
      sinon.stub(UsersFetcher, 'findAndCreateAff').returns(pending.promise);
      render(reviewProps());
      open();

      act(() => { modal.onAddAff(creator(6), ''); });
      closeFully();
      await act(async () => { pending.resolve({ id: 3, aff_output: 'Dept C, Org C, Italy' }); await flush(); });

      expect(container.textContent).toContain('Authors & Reviewers');
      expect(modal.state.taggData).toBe(null);
    });

    it('keeps it out of the copy of a reopened modal', async () => {
      const pending = deferred();
      sinon.stub(UsersFetcher, 'findAndCreateAff').returns(pending.promise);
      render(reviewProps());
      open();

      act(() => { modal.onAddAff(creator(6), ''); });
      closeFully();
      open();
      await act(async () => { pending.resolve({ id: 3, aff_output: 'Dept C, Org C, Italy' }); await flush(); });

      expect(creator(6).affiliationIds).toEqual([2]);
    });

    it('drops refreshed ORCID iDs', async () => {
      const pending = deferred();
      sinon.stub(CollaboratorFetcher, 'loadOrcidByUserId').returns(pending.promise);
      render(reviewProps());
      open();

      act(() => { modal.loadOrcid(); });
      closeFully();
      await act(async () => { pending.resolve({ orcids: [{ id: 6, orcid: '0000-0001-0000-0006' }] }); await flush(); });

      expect(container.textContent).toContain('Authors & Reviewers');
      expect(modal.state.taggData).toBe(null);
    });
  });

  // The fetchers resolve to { error } when a request fails (spec/javascripts/fetchers).
  describe('a request that fails', () => {
    it('reports a save', async () => {
      RepositoryFetcher.saveRepoAuthors.resolves({ error: 'The authors could not be saved. Please try again.' });
      render(reviewProps());
      open();
      set({ behalfConfirmed: true });

      await act(async () => { modal.onSave(); await flush(); });

      expect(modal.state.error).toBe('The authors could not be saved. Please try again.');
      expect(modal.state.saving).toBe(false);
      expect(modal.state.modalShow).toBe(true);
    });

    it('reports an affiliation that was not added', async () => {
      sinon.stub(UsersFetcher, 'findAndCreateAff').resolves({ error: 'Organization is missing' });
      render(reviewProps());
      open();

      await act(async () => { modal.onAddAff(creator(6), ''); await flush(); });

      expect(modal.state.error).toBe('Organization is missing');
      expect(creator(6).affiliationIds).toEqual([2]);
    });

    it('reports ORCID iDs that were not loaded', async () => {
      sinon.stub(CollaboratorFetcher, 'loadOrcidByUserId').resolves({ error: '401 Unauthorized' });
      render(reviewProps());
      open();

      await act(async () => { modal.loadOrcid(); await flush(); });

      expect(modal.state.error).toBe('401 Unauthorized');
      expect(modal.state.loadingOrcid).toBe(false);
    });

    it('reports a profile that was not loaded', async () => {
      sinon.stub(CollaboratorFetcher, 'loadProfileAffiliations')
        .resolves({ error: 'Could not load the profile. Please try again.' });
      render(reviewProps());
      open();

      await act(async () => { modal.onUseProfileAffs(creator(6), ''); await flush(); });

      expect(noteFor(6)).toEqual({
        variant: 'danger', text: 'Could not load the profile. Please try again.',
      });
      expect(creator(6).affiliationIds).toEqual([2]);
    });
  });

  // The endpoint answers a reviewer for anyone, anyone else for their own profile and those of
  // their collaborators.
  describe('the profile affiliations action', () => {
    const offeredFor = () => Array.from(document.querySelectorAll('.repo-authors-person'))
      .filter((row) => row.textContent.includes('Use profile affiliations'))
      .map((row) => row.querySelector('.repo-authors-person__name').textContent);

    it('is offered to a reviewer for everyone', async () => {
      render(reviewProps());
      await act(async () => { await flush(); });
      open();

      expect(offeredFor()).toEqual(['Con Tributor', 'Con Tributor', 'Au Thor']);
    });

    it('is offered for the user and their collaborators', async () => {
      currentUser = { id: 5, type: 'Person', is_reviewer: false };
      CollaboratorFetcher.fetchMyCollaborations.resolves({ authors: [{ id: 6, name: 'Au Thor', type: 'Person' }] });
      render(reviewProps());
      await act(async () => { await flush(); });
      open();

      expect(offeredFor()).toEqual(['Con Tributor', 'Con Tributor', 'Au Thor']);
    });

    it('is not offered for anyone else', async () => {
      currentUser = { id: 5, type: 'Person', is_reviewer: false };
      render(reviewProps());
      await act(async () => { await flush(); });
      open();

      expect(offeredFor()).toEqual(['Con Tributor', 'Con Tributor']);
    });
  });

  describe('using the profile affiliations', () => {
    const useProfile = async (response, person = () => creator(6)) => {
      sinon.stub(CollaboratorFetcher, 'loadProfileAffiliations').resolves(response);
      await act(async () => { modal.onUseProfileAffs(person(), ''); await flush(); });
    };

    it('replaces the affiliations with those of the profile', async () => {
      render(reviewProps());
      open();

      await useProfile({ affiliations: [{ id: 6, affiliations: [{ id: 3, label: 'Dept C, Org C, Italy' }] }] });

      expect(creator(6).affiliationIds).toEqual([3]);
      expect(modal.state.taggData.affiliations[3]).toBe('Dept C, Org C, Italy');
    });

    it('says so when the profile has no current affiliation', async () => {
      render(reviewProps());
      open();

      await useProfile({ affiliations: [{ id: 6, affiliations: [] }] });

      expect(noteFor(6).text).toMatch(/no current affiliation/);
      expect(creator(6).affiliationIds).toEqual([2]);
    });

    // The endpoint answers only for Person and Collaborator users that still exist.
    it('says so when no profile was found', async () => {
      render(reviewProps());
      open();

      await useProfile({ affiliations: [] });

      expect(noteFor(6).text).toMatch(/No profile was found/);
      expect(creator(6).affiliationIds).toEqual([2]);
    });

    it('takes the ORCID iD of the profile, for each entry of the person', async () => {
      render(reviewProps());
      open();

      const profile = {
        id: 5, orcid: '0000-0002-1825-0097', affiliations: [{ id: 1, label: 'Dept A, Org A, Germany' }],
      };
      await useProfile({ affiliations: [profile] }, () => creator(5));

      expect(creator(5).ORCID).toBe('0000-0002-1825-0097');
      expect(modal.state.taggData.contributors.ORCID).toBe('0000-0002-1825-0097');
      expect(noteFor(5).text).toBe('Updated the ORCID iD from the profile.');
    });

    it('takes the ORCID iD of a profile without a current affiliation', async () => {
      render(reviewProps());
      open();

      await useProfile({ affiliations: [{ id: 6, orcid: '0000-0002-1825-0097', affiliations: [] }] });

      expect(creator(6).ORCID).toBe('0000-0002-1825-0097');
      expect(creator(6).affiliationIds).toEqual([2]);
      expect(noteFor(6).text).toMatch(/only the ORCID iD was updated/);
    });

    it('keeps the ORCID iD when the profile has none', async () => {
      render(reviewProps());
      open();

      await useProfile(
        { affiliations: [{ id: 5, orcid: null, affiliations: [{ id: 3, label: 'Dept C, Org C, Italy' }] }] },
        () => creator(5),
      );

      expect(creator(5).ORCID).toBe('0000-0001-0000-0005');
      expect(noteFor(5).text).toBe('Updated the affiliations from the profile.');
    });

    it('finds the profile of a person whose id is stored as text', async () => {
      const props = reviewProps();
      props.taggData.creators[1].id = '6';
      render(props);
      open();

      await useProfile(
        { affiliations: [{ id: 6, affiliations: [{ id: 3, label: 'Dept C, Org C, Italy' }] }] },
        () => creator('6'),
      );

      expect(creator('6').affiliationIds).toEqual([3]);
    });
  });

  // An embargo's author list is the union of its submissions' lists, so a person whose affiliations
  // differ between submissions is listed once per variant (EmbargoCol#refresh_embargo_metadata).
  describe('an author listed twice', () => {
    const twiceProps = () => {
      const props = embargoProps();
      props.taggData.creators = [
        { id: 921, name: 'Twi Ce', affiliationIds: [1] },
        { id: 6, name: 'Au Thor', affiliationIds: [2] },
        { id: 921, name: 'Twi Ce', affiliationIds: [2] },
      ];
      props.taggData.author_ids = [921, 6, 921];
      return props;
    };
    const rows = () => modal.state.taggData.creators;

    it('renders each entry without a key clash', () => {
      const errors = sinon.stub(console, 'error');
      render(twiceProps());
      open();

      expect(errors.args.filter(([msg]) => String(msg).includes('same key'))).toEqual([]);
      expect(document.querySelectorAll('.repo-authors-person').length).toBe(4);
    });

    it('adds an affiliation to the entry it was added on only', async () => {
      sinon.stub(UsersFetcher, 'findAndCreateAff').resolves({ id: 3, aff_output: 'Dept C, Org C, Italy' });
      render(twiceProps());
      open();

      await act(async () => { modal.onAddAff(rows()[2], ''); await flush(); });

      expect(rows().map((c) => c.affiliationIds)).toEqual([[1], [2], [2, 3]]);
    });

    it('takes the profile affiliations for the entry they were asked for only', async () => {
      const profile = { id: 921, orcid: null, affiliations: [{ id: 3, label: 'Dept C, Org C, Italy' }] };
      sinon.stub(CollaboratorFetcher, 'loadProfileAffiliations').resolves({ affiliations: [profile] });
      render(twiceProps());
      open();

      await act(async () => { modal.onUseProfileAffs(rows()[0], ''); await flush(); });

      expect(rows().map((c) => c.affiliationIds)).toEqual([[3], [2], [2]]);
    });

    it('removes only the entry it was asked to, and keeps the person listed', () => {
      render(twiceProps());
      open();

      act(() => { modal.handleDeleteAuthor(rows()[2]); });

      expect(rows().map((c) => c.affiliationIds)).toEqual([[1], [2]]);
      expect(modal.state.taggData.author_ids).toEqual([921, 6, 921]);
    });

    it('sends each entry as it was shown, without anything the modal added', async () => {
      render(twiceProps());
      open();
      set({ behalfConfirmed: true });

      await act(async () => { modal.onSave(); await flush(); });

      const [{ taggData: sent }] = RepositoryFetcher.saveRepoAuthors.firstCall.args;
      expect(sent.creators.map((c) => Object.keys(c).sort())).toEqual(
        Array(3).fill(['affiliationIds', 'affiliations', 'id', 'name']),
      );
    });

    it('adds an affiliation to an author without an id', async () => {
      sinon.stub(UsersFetcher, 'findAndCreateAff').resolves({ id: 3, aff_output: 'Dept C, Org C, Italy' });
      const props = reviewProps();
      props.taggData.creators.push({ name: 'No Id', affiliationIds: [] });
      render(props);
      open();

      await act(async () => { modal.onAddAff(rows()[2], ''); await flush(); });

      expect(rows()[2].affiliationIds).toEqual([3]);
    });
  });

  describe('editing the lists', () => {
    const colleague = {
      id: 30,
      name: 'Col League',
      first_name: 'Col',
      last_name: 'League',
      type: 'Person',
      current_affiliations: [{ id: 7, department: 'Dept G', organization: 'Org G', country: 'Spain' }],
    };
    const guest = { id: 31, name: 'Gu Est', type: 'Collaborator', current_affiliations: [] };
    const renderWithCollaborators = async (props = reviewProps()) => {
      CollaboratorFetcher.fetchMyCollaborations.resolves({ authors: [colleague, guest] });
      render(props);
      await act(async () => { await flush(); });
      open();
    };
    const optionOf = (collaborator) => ({ label: collaborator.name, value: collaborator.id, collaborator });

    it('adds a collaborator as an author, with their current affiliations', async () => {
      await renderWithCollaborators();

      set({ selectedAuthor: optionOf(colleague) });
      act(() => { modal.onAddNewAuthor(); });

      expect(creator(30)).toMatchObject({ name: 'Col League', affiliationIds: [7] });
      expect(modal.state.taggData.affiliations[7]).toBe('Dept G, Org G, Spain');
      expect(modal.state.taggData.author_ids).toEqual([5, 6, 30]);
    });

    it('adds and removes a reviewer', async () => {
      await renderWithCollaborators();

      set({ selectedReviewer: optionOf(colleague) });
      act(() => { modal.onAddNewReviewer(); });
      act(() => { modal.handleDeleteLeader(0); });

      expect(modal.state.leaders).toEqual([{ id: 30, name: 'Col League' }]);
    });

    it('refuses a reviewer without an account', async () => {
      await renderWithCollaborators({ ...reviewProps(), leaders: [{ id: 31, name: 'Gu Est' }] });
      set({ behalfConfirmed: true });

      act(() => { modal.onSave(); });

      expect(modal.state.error).toMatch(/without an account cannot be group lead reviewers: Gu Est/);
      expect(RepositoryFetcher.saveRepoAuthors.called).toBe(false);
    });

    it('removes an affiliation from that author only', () => {
      render(reviewProps());
      open();

      act(() => { modal.onDeleteAff(creator(5), 1, ''); });

      expect(creator(5).affiliationIds).toEqual([]);
      expect(modal.state.taggData.contributors.affiliationIds).toEqual([1]);
    });

    it('clears a department that does not fit a newly picked organization', async () => {
      PublicFetcher.fetchAllAffiliationData.resolves({
        countries: [],
        organizations: { 'Org A': { departments: { 'Dept A': 1 } }, 'Org B': { departments: { 'Dept B': 1 } } },
      });
      render(reviewProps());
      await act(async () => { await flush(); });
      open();
      const key = creator(6).rowKey;

      act(() => { modal.handleInputChange(`${key}@line_department`, { value: 'Dept A' }); });
      act(() => { modal.handleInputChange(`${key}@line_organization`, { value: 'Org A' }); });
      expect(modal.state.fields[`${key}@line_department`]).toBe('Dept A');

      act(() => { modal.handleInputChange(`${key}@line_organization`, { value: 'Org B' }); });
      expect(modal.state.fields[`${key}@line_department`]).toBe('');
    });
  });

  // save_repo_authors also accepts an Array of contributors, which the modal neither shows nor edits.
  describe('contributors it does not edit', () => {
    const saved = async (contributors) => {
      const props = reviewProps();
      props.taggData.contributors = contributors;
      render(props);
      open();
      set({ behalfConfirmed: true });
      await act(async () => { modal.onSave(); await flush(); });
      return RepositoryFetcher.saveRepoAuthors.firstCall.args[0].taggData.contributors;
    };

    it('sends an Array of contributors back as it was', async () => {
      const contributors = [{ id: 5, name: 'Con Tributor', affiliationIds: [1] }];

      expect(await saved(contributors)).toEqual(contributors);
      expect(document.querySelector('#repo-authors-contributor-title')).toBe(null);
    });

    it('works without a contributor', async () => {
      expect(await saved(undefined)).toBeUndefined();
      expect(document.querySelector('#repo-authors-contributor-title')).toBe(null);
    });
  });
});
