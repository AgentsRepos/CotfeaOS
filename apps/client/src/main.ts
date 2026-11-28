import { createApp } from 'vue'
import { createPinia } from 'pinia'
import App from './App.vue'
import './style.css'

// Pinia is installed once here; the WindowManager registry (stores/window.ts) is
// the single owner of all window instances. Nothing about windows is persisted.
createApp(App).use(createPinia()).mount('#app')
