import _ from 'lodash';
import alt from 'src/stores/alt/alt';
import AttachmentFetcher from 'src/fetchers/AttachmentFetcher';
import ReportsFetcher from 'src/fetchers/ReportsFetcher';
import ReportTemplateFetcher from 'src/fetchers/ReportTemplateFetcher';
import UIFetcher from 'src/fetchers/UIFetcher';
import NotificationActions from 'src/stores/alt/actions/NotificationActions';
import { GetTypeIds, LoadPreviewIds, MissingPreviews } from 'src/utilities/ReportHelper';

const missingIds = (ids, loaded) => ids.filter((id) => !loaded.some((o) => o.id === id));

// UIFetcher.loadReport logs a failed request and resolves undefined.
const NO_OBJS = { samples: [], reactions: [] };

// Elements already reported as having no preview. Their ids are requested
// again on every Preview/Label switch, and one warning per report is enough.
const reportedMissing = new Set();

// The server looks up ids in one collection: the user's "All" collection, or
// the currentCollection when one is sent. "All" holds every owned element,
// wherever the report picked it up, but misses shared and synced ones, so the
// ids it does not return are asked for again in the open collection. `failed`
// tells a failed request apart from elements the server does not have.
export const fetchReviewObjs = (targets, currentCollection) => (
  UIFetcher.loadReport(targets, 'elements').then((result) => {
    const owned = result || NO_OBJS;
    const rest = {
      sample: { checkedIds: missingIds(targets.sample.checkedIds, owned.samples) },
      reaction: { checkedIds: missingIds(targets.reaction.checkedIds, owned.reactions) },
    };
    const anyMissing = rest.sample.checkedIds.length > 0 || rest.reaction.checkedIds.length > 0;
    if (!currentCollection?.id || !anyMissing) return { ...owned, failed: !result };

    const { id, is_sync_to_me: isSyncToMe } = currentCollection;
    const params = { ...rest, currentCollection: { id, is_sync_to_me: !!isSyncToMe } };
    return UIFetcher.loadReport(params, 'elements').then((more) => {
      const shared = more || NO_OBJS;
      return {
        samples: [...owned.samples, ...shared.samples],
        reactions: [...owned.reactions, ...shared.reactions],
        failed: !result || !more,
      };
    });
  })
);

class ReportActions {
  updateImgFormat = value => value
  updateTemplate = value => value

  updateSplSettings = target => target
  toggleSplSettingsCheckAll = () => null

  updateRxnSettings = target => target
  toggleRxnSettingsCheckAll = () => null

  updateSiRxnSettings = target => target
  toggleSiRxnSettingsCheckAll = () => null

  updateConfigs = target => target
  toggleConfigsCheckAll = () => null

  generateReport = report => (dispatch) => {
    ReportsFetcher.create(report)
      .then((result) => {
        dispatch(result);
      }).catch((errorMessage) => {
        console.log(errorMessage);
      });
  }

  updateDefaultTags = dTags => dTags
  move = ({ sourceTag, targetTag }) => ({ sourceTag, targetTag })

  getArchives = () => (dispatch) => {
    ReportsFetcher.fetchArchives()
      .then((result) => {
        dispatch(result);
      }).catch((errorMessage) => {
        console.log(errorMessage);
      });
  }

  updateProcessQueue = oriQueue => (dispatch) => {
    ReportsFetcher.fetchDownloadable(oriQueue)
      .then((result) => {
        dispatch(result);
      }).catch((errorMessage) => {
        console.log(errorMessage);
      });
  }

  updateFileName = e => e.target.value
  updateFileDescription = e => e.target.value
  updateActiveKey = key => key
  downloadReport = (id, template) => ({ id, template })

  clone = (archive) => {
    reportedMissing.clear();
    const sampleIds = GetTypeIds(archive.objects, 'sample');
    const reactionIds = GetTypeIds(archive.objects, 'reaction');
    const uiState = {
      sample: { checkedIds: sampleIds },
      reaction: { checkedIds: reactionIds },
    };
    return (dispatch) => {
      UIFetcher.loadReport(uiState, 'lists')
        .then((result) => {
          dispatch({ objs: result, archive, defaultObjTags: { sampleIds, reactionIds } });
        }).catch((errorMessage) => {
          console.log(errorMessage);
        });
    };
  }

  delete = archive => (dispatch) => {
    ReportsFetcher.deleteArchive(archive.id)
      .then((result) => {
        dispatch(result);
      }).catch((errorMessage) => {
        console.log(errorMessage);
      });
  }

  remove = target => target
  reset = () => {
    reportedMissing.clear();
    return null;
  }
  updMSVal = (moleculeId, value) => ({ moleculeId, value })

  updateThumbNails = attIds => (dispatch) => {
    AttachmentFetcher.fetchThumbnails(attIds)
      .then((result) => {
        dispatch(result);
      }).catch((errorMessage) => {
        console.log(errorMessage);
      });
  }

  fetchTemplates = () => (dispatch) => {
    ReportTemplateFetcher.fetchTemplates()
      .then((result) => {
        dispatch(result);
      }).catch((errorMessage) => {
        console.log(errorMessage);
      });
  }

  updateCheckedTags = ({ uiState, reportState }) => {
    const { sample, reaction, currentCollection } = uiState;
    const { selectedObjTags, defaultObjTags } = reportState;
    const sampleCheckedIds = sample.checkedIds.toArray();
    const reactionCheckedIds = reaction.checkedIds.toArray();
    const { sampleIds, reactionIds } = selectedObjTags;
    const dfSIds = _.difference(sampleCheckedIds, sampleIds)
      .filter(id => !defaultObjTags.sampleIds.includes(id));
    const dfRIds = _.difference(reactionCheckedIds, reactionIds)
      .filter(id => !defaultObjTags.reactionIds.includes(id));

    const elementAdded = dfSIds.length > 0 || dfRIds.length > 0
      || sample.checkedAll || reaction.checkedAll;

    const elementSubs = _.difference(sampleIds, sampleCheckedIds).length > 0
      || _.difference(reactionIds, reactionCheckedIds).length > 0;

    if (elementAdded) {
      return (dispatch) => {
        UIFetcher.loadReport(
          {
            sample, reaction, currentCollection, selectedTags: selectedObjTags,
          },
          'lists',
        ).then((result) => {
          const newTags = {
            sampleIds: result.samples.map(e => e.id),
            reactionIds: result.reactions.map(e => e.id)
          };
          dispatch({ newTags, newObjs: result });
        }).catch((errorMessage) => {
          console.log(errorMessage);
        });
      };
    } else if (elementSubs) {
      return (dispatch) => {
        const newTags = {
          sampleIds: sampleCheckedIds,
          reactionIds: reactionCheckedIds
        };
        const result = { samples: [], reactions: [] };
        dispatch({ newTags, newObjs: result });
      };
    }
    return (dispatch) => {
      dispatch({ newTags: false, newObjs: false });
    };
  }

  loadReview = ({ reportState, currentCollection }) => {
    const targets = LoadPreviewIds(reportState);
    return (dispatch) => {
      fetchReviewObjs(targets, currentCollection)
        .then((result) => {
          if (result.failed) {
            NotificationActions.add({
              title: 'Preview not loaded',
              message: 'The previews could not be loaded. Please try again.',
              level: 'error',
              position: 'tr',
              autoDismiss: 10,
            });
          } else {
            const missing = MissingPreviews(targets, result, reportState.selectedObjs)
              .filter(({ key }) => !reportedMissing.has(key));
            missing.forEach(({ key }) => reportedMissing.add(key));
            if (missing.length > 0) {
              NotificationActions.add({
                title: 'Preview incomplete',
                message: `No preview could be loaded for: ${missing.map((m) => m.label).join(', ')}. `
                  + 'They are left out of Preview and Label but stay in the report.',
                level: 'warning',
                position: 'tr',
                autoDismiss: 10,
              });
            }
          }
          dispatch({ objs: result });
        }).catch((errorMessage) => {
          console.log(errorMessage);
          // The loading spinner closes on this action; without a dispatch it
          // would block the page.
          dispatch({ objs: undefined });
        });
    };
  }
}

export default alt.createActions(ReportActions);
