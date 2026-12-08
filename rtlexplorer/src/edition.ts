declare const __LOCAL_EXPLORER__: boolean, __ATLAS_BASE__: string, __REFERENCE_BASE__: string
export const localBuild = __LOCAL_EXPLORER__
export const scanMode = localBuild && window.location.pathname.replace(/\/$/,'') === '/scan'
export const manualMode = localBuild && !scanMode
export const atlasBase = __ATLAS_BASE__
export const referenceBase = __REFERENCE_BASE__
export const frozenSourceNotice = '此页使用发布时的快照。实时源码请在「扫描工作区」查看。'
