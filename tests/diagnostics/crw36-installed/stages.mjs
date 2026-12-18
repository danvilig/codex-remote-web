import {readFileSync} from 'node:fs';

const enums=JSON.parse(readFileSync(new URL('./stages.json',import.meta.url),'utf8'));
export const knownOwnerProbeStage=(value)=>enums.ownerProbe.includes(value);
export const knownNativeStage=(value)=>enums.native.includes(value)||knownOwnerProbeStage(value);
export const knownInstallerStage=(value)=>enums.installer.includes(value)||enums.transport.includes(value)||knownNativeStage(value);
export function annotate(result,enabled,value,previous) {
  if(!enabled)return result;
  const diagnosticStage=knownInstallerStage(value)?value:'native_stage_missing';
  const prior=knownInstallerStage(previous)&&previous!==diagnosticStage&&previous!=='native_qualified';
  return {...result,diagnosticStage,...(prior?{priorStage:previous}:{})};
}
