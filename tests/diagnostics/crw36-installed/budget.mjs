import { setTimeout as delay } from 'node:timers/promises';
const clock=()=>Number(process.hrtime.bigint()/1000000n);
export class Deadline {
  constructor(endMs, now=clock) { this.endMs=endMs; this.now=now; }
  static after(ms,now=clock) { return new Deadline(now()+ms,now); }
  remaining(cap=Infinity) {
    const ms=Math.floor(Math.min(this.endMs-this.now(),cap));
    if(!(ms>0))throw new Error('controlled diagnostic deadline');
    return ms;
  }
  sub(cap) { return new Deadline(this.now()+this.remaining(cap),this.now); }
  async pause(ms) {
    if(this.remaining(ms)<ms)throw new Error('controlled pause exceeds remaining deadline');
    await delay(ms);
    this.remaining();
  }
  // Pure pre/post check for local file/metadata calls. A timed-out mutator
  // is not raced and then forgotten; it must actually settle before proceeding.
  async io(operation) {
    this.remaining();
    const value=await operation();
    this.remaining();
    return value;
  }
  static inherited(raw,cap,now=clock) {
    if(raw===undefined)return Deadline.after(cap,now);
    if(typeof raw!=='string'||!/^\d{1,16}$/.test(raw))throw new Error('invalid parent deadline');
    const n=Number(raw);
    if(!Number.isSafeInteger(n)||n<=now())throw new Error('expired parent deadline');
    return new Deadline(Math.min(n,now()+cap),now);
  }
}
