// Thrown when the hook stops short of its Lambda deadline; the studio caller retries, which resumes the deletion.
export class SyncDeleteNotFinished extends Error {
  constructor() {
    super("Sync deletion not finished before the deadline; retry to resume");
    this.name = "SyncDeleteNotFinished";
  }
}
