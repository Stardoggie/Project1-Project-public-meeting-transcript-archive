import { createRouter, createWebHistory } from 'vue-router'
import HomeView from '../views/HomeView.vue'
import { loadSession, session } from '@/session'

const router = createRouter({
  history: createWebHistory(import.meta.env.BASE_URL),
  routes: [
    {
      path: '/',
      name: 'home',
      component: HomeView,
    },
    {
      // Anyone not signed in comes here first, as /signin?next=/chat
      path: '/signin',
      name: 'signin',
      component: () => import('../views/SignInView.vue'),
    },
    {
      // The chatbot: only for accounts the clerks made, so it needs a sign-in
      path: '/chat',
      name: 'chat',
      component: () => import('../views/ChatView.vue'),
      meta: { needsSignIn: true },
    },
  ],
  // Start each new page at the top
  scrollBehavior: () => ({ top: 0 }),
})

// Pages that need a sign-in send anyone not signed in to sign in first. Waiting for Django's answer also means the
// CSRF cookie is set before the page makes its first POST.
router.beforeEach(async (to) => {
  if (!to.meta.needsSignIn) return true
  if (!session.loaded) await loadSession()
  if (!session.authenticated) return { path: '/signin', query: { next: to.fullPath } }
  return true
})

export default router
