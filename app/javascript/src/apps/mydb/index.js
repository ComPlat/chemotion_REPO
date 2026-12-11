// Chemotion Repository Configuration
// This file is part of the Chemotion Repository project.
// It is licensed under the GNU General Public License v3.0 or later.

import React from 'react';
import ReactDOM from 'react-dom';
import * as Sentry from '@sentry/react';
import { Integrations } from '@sentry/tracing';
import Aviator from 'aviator';
import { DndProvider } from 'react-dnd';
import { TouchBackend } from 'react-dnd-touch-backend';
import { HTML5Backend } from 'react-dnd-html5-backend';
import { MultiBackend, TouchTransition } from 'dnd-multi-backend';
import App from 'src/apps/mydb/App';
import appRoutes from 'src/apps/mydb/routes';
import { RootStore, StoreContext } from 'src/stores/mobx/RootStore';

// Chemotion Repository
import { RepoRootStore, RepoStoreContext } from 'src/repo/stores/RepoRootStore';
import initPublicRoutes from 'src/repo/libHome/homeRoutes';
import { ignoreErrors, denyUrls } from 'src/apps/mydb/sentryFilters';

// The DSN and sample rate are injected by the Rails layout (application.haml)
// from ENV at request time. They are deliberately NOT read from process.env:
// webpack bakes those at build time and the frontend build never loads .env,
// so the value was always undefined and Sentry silently stayed disabled.
const metaContent = (name) => document.querySelector(`meta[name="${name}"]`)?.content;

const sentryDsn = metaContent('sentry-frontend-dsn');
const sentrySampleRate = parseFloat(metaContent('sentry-frontend-sample-rate'));

if (sentryDsn) {
  Sentry.init({
    sendClientReports: false,
    dsn: sentryDsn,
    integrations: [new Integrations.BrowserTracing()],

    // Set tracesSampleRate to 1.0 to capture 100%
    // of transactions for performance monitoring.
    // We recommend adjusting this value in production
    tracesSampleRate: Number.isNaN(sentrySampleRate) ? undefined : sentrySampleRate,

    ignoreErrors,
    denyUrls,
  });
}
const backendOptions = {
  backends: [
    {
      id: 'touch',
      backend: TouchBackend, // Touch Drag Support
      options: { enableMouseEvents: true },
      transition: TouchTransition, // Detects if touch is used
    },
    {
      id: 'html5',
      backend: HTML5Backend, // Mouse Drag Support
    },
  ],
};
document.addEventListener('DOMContentLoaded', () => {
  const domElement = document.getElementById('app');
  if (domElement) {
    const repoRootStore = RepoRootStore.create({});
    ReactDOM.render(
      <StoreContext.Provider value={RootStore.create({})}>
        <RepoStoreContext.Provider value={repoRootStore}>
          <DndProvider backend={MultiBackend} options={backendOptions}>
            <App />
          </DndProvider>
        </RepoStoreContext.Provider>
      </StoreContext.Provider>,
      domElement
    );
    appRoutes().then(() => {
      // initPublicRoutes();
      Aviator.dispatch();
    });
  }
});
