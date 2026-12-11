import PublicActions from 'src/repo/actions/PublicActions';
import PublicFetcher from 'src/repo/fetchers/PublicFetcher';
import RepoNavListTypes from 'src/repo/repoHome/RepoNavListTypes';
import ReviewActions from 'src/repo/actions/ReviewActions';
import EmbargoActions from 'src/repo/actions/EmbargoActions';
import { seedMoleculeArchiveSearch } from 'src/repo/chemrepo/publicationSearch/searchSeed';

const routes = {
  '/': 'root',
  target: {
    // replace, not push: '/home' is only ever a staging URL on its way to
    // '/home/welcome'. A pushState here leaves a history entry that popstate
    // immediately bounces forward again, so Back can never escape the home page.
    root: function(e) {
      Aviator.navigate('/home/welcome', { replace: true })
    }
  },

  '/welcome': {
    target: {
      show: function(e) {
        PublicActions.openRepositoryPage("welcome")
      },
    },
    '/': 'show'
  },

  '/home': {
    target: {
      show: function(e) {
        PublicActions.openRepositoryPage("home")
      },
    },
    '/': 'show'
  },
  '/publications': {
    target: {
      show: function(e) {
        // PublicationSearchPage owns its own fetch + loading lifecycle.
        PublicActions.openRepositoryPage(`publications=${RepoNavListTypes.REACTION}`);
      },
    },
    '/': 'show',
  },
  '/genericHub': {
    target: {
      show: function(e) {
        PublicActions.openRepositoryPage('genericHub')
      },
    },
    '/': 'show'
  },
  '/publication_search': {
    target: {
      show: function(e) {
        PublicActions.openRepositoryPage(`publications=${RepoNavListTypes.PUBLICATION_SEARCH}`);
      },
    },
    '/': 'show'
  },
  // Old Molecule Archive links: the archive is now a data type of the
  // publication search. replace, so Back does not bounce through this URL again.
  '/moleculeArchive': {
    target: {
      show: function(e) {
        seedMoleculeArchiveSearch();
        Aviator.navigate('/home/publications', { replace: true });
      },
    },
    '/': 'show'
  },
  '/moleculeArchive': {
    target: {
      show: function(e) {
        PublicActions.getMolecules({ listType: RepoNavListTypes.MOLECULE_ARCHIVE });
        PublicActions.openRepositoryPage(`publications=${RepoNavListTypes.MOLECULE_ARCHIVE}`)
      },
    },
    '/': 'show'
  },
  '/review': {
    target: {
      show: function(e) {
        PublicActions.openRepositoryPage("review")
      },
    },
    '/': 'show'
  },
  '/about': {
    target: {
      show: function(e) {
        PublicActions.openRepositoryPage("about")
      },
    },
    '/': 'show'
  },
  '/contact': {
    target: {
      show: function(e) {
        PublicActions.openRepositoryPage("contact")
      },
    },
    '/': 'show'
  },

  '/newsroom': {
    target: {
      list: function (e) {
        PublicActions.articles();
      },
      show: function (e) {
        PublicActions.displayArticle(e.params.key)
      },
    },
    '/': 'list',
    '/:key': 'show'
  },

  '/newseditor': {
    target: {
      edit: function (e) {
        PublicActions.editArticle(e.params.key)
      },
      show: function (e) {
        PublicActions.editArticle('new')
      },
    },
    '/show': 'show',
    '/:key': 'edit'
  },

  '/howtoeditor': {
    target: {
      edit: function (e) {
        PublicActions.editHowTo(e.params.key)
      },
      show: function (e) {
        PublicActions.editHowTo('ein')
      },
    },
    '/show': 'show',
    '/:key': 'edit'
  },

  '/directive': {
    target: {
      show: function(e) {
        PublicActions.openRepositoryPage("directive")
      },
    },
    '/': 'show'
  },

  '/preservation': {
    target: {
      show: function(e) {
        PublicActions.openRepositoryPage("preservation")
      },
    },
    '/': 'show'
  },

  '/imprint': {
    target: {
      show: function(e) {
        PublicActions.openRepositoryPage("imprint")
      },
    },
    '/': 'show'
  },

  '/privacy': {
    target: {
      show: function(e) {
        PublicActions.openRepositoryPage("privacy")
      },
    },
    '/': 'show'
  },

  '/accessibility': {
    target: {
      show: function(e) {
        PublicActions.openRepositoryPage("accessibility")
      },
    },
    '/': 'show'
  },

  '/datasets': {
    target: {
      show: function(e) {
        PublicActions.displayDataset(e.params.datasetId)
      },
    },
    '/:datasetId': 'show'
  },

  '/molecules': {
    target: {
      show: function(e) {
        PublicActions.displayMolecule(e.params.moleculeId, null, e.params.suffix)
      },
      tag: function (e) {
        if (e.params.version === 'undefined') {
          PublicActions.displayMolecule(e.params.moleculeId, null, e.params.suffix)
        } else {
          PublicActions.displayMolecule(e.params.moleculeId, null, `${e.params.suffix}/${e.params.version}`)
        }
      }
    },
    '/:moleculeId/:suffix/:version': 'tag',
    '/:moleculeId': 'show'
  },

  '/reactions': {
    target: {
      show: function(e) {
        PublicActions.displayReaction(e.params.reactionId)
      },
    },
    '/:reactionId': 'show'
  },

  '/collection': {
    target: {
      show: function(e) {
        PublicActions.displayCollection(e.params.collectionId)
      },
    },
    '/:collectionId': 'show'
  },

  '/pid': {
    target: {
      show: function(e) {
        PublicFetcher.queryPid({id: e.params.id})
        }
    },
    '/:id': 'show'
  },

  '/inchikey': {
    target: {
      show: function(e) {
        let url = e.uri.replace("/inchikey/", "")
        let query = url.split(".")

        if (query.length > 0) {
          let version = query[1] || ""
          let splitIndex = query[0].indexOf("/")
          if (splitIndex < 0) splitIndex = query[0].length
          let params = {
            inchikey: query[0].substring(0, splitIndex),
            type:  query[0].substring(splitIndex + 1),
            version: version
          }

          PublicFetcher.queryInchikey(params)
        }

      },
    },
    '/*': 'show'
  },

  '/review_reaction': {
    target: {
      show: function(e) {
        ReviewActions.displayReviewReaction(e.params.reactionId)
      },
    },
    '/:reactionId': 'show'
  },

  '/review_sample': {
    target: {
      show: function(e) {
        ReviewActions.displayReviewSample(e.params.sampleId)
      },
    },
    '/:sampleId': 'show'
  },

  '/embargo': {
    target: {
      list: function (e) {
        PublicActions.openRepositoryPage("embargo");
      },
      show: function (e) {
        EmbargoActions.displayReviewEmbargo(e.params.elementType, e.params.elementId)
      },
    },
    '/': 'list',
    '/:elementType/:elementId': 'show'
  },

  '/howto': {
    target: {
      list: function (e) {
        PublicActions.howtos();
      },
      show: function (e) {
        PublicActions.displayHowTo(e.params.key)
      },
    },
    '/': 'list',
    '/:key': 'show'
  },
}

export default function() {
  Aviator.root = '/home'
  Aviator.pushStateEnabled = true
  Aviator.setRoutes(routes)
}
