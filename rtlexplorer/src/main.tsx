import React from 'react'
import ReactDOM from 'react-dom/client'
import '@xyflow/react/dist/style.css'
import './styles.css'
import App from './App'
import { ReferenceAtlas } from './components/DrawioAtlas'
import { referenceBase } from './edition'

ReactDOM.createRoot(document.getElementById('root')!).render(
  <React.StrictMode>
    {referenceBase && location.pathname.replace(/\/$/,'') === '/reference' ? <ReferenceAtlas/> : <App/>}
  </React.StrictMode>,
)
