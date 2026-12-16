# External Storage

> **NOTE**: External storage is **Experimental**. The API may change in the future.

Temporal stores every workflow argument, activity result, signal, and heartbeat detail in workflow history, and limits
the size of each one. External storage moves large payloads out of history. Payloads at or above a size threshold are
written to storage you control and replaced by a small reference. The receiving side resolves the reference before your
code runs, so workflow and activity code does not change.

This sample implements a custom storage driver that keeps payloads on the local filesystem. A client in one process
passes a 1 MiB argument to a worker in another process, and neither puts it in the Temporal database.

## How it works

External storage is set on the data converter of both the client and the worker:

```ruby
Temporalio::Converters::DataConverter.new(
  external_storage: Temporalio::Converters::ExternalStorage.new(
    drivers: [FileSystemStorageDriver.new(root_dir:)],
    payload_size_threshold: 32 * 1024
  )
)
```

A driver subclasses `Temporalio::Converters::StorageDriver` and implements four methods:

* `name` - written into each reference. It must match across processes and stay stable while any history refers to it.
* `type` - identifies the implementation, and is reported in worker heartbeats.
* `store(context, payloads)` - returns one `StorageDriverClaim` per payload, in the same order.
* `retrieve(context, claims)` - returns one payload per claim, in the same order.

A claim holds a `Hash` of strings that the driver later uses to find the payload. Claims are recorded in workflow
history, so keep them small and free of secrets. This driver's claims leave out the storage directory, because another
worker may mount the same storage at a different path.

`context.target` on `store` says which workflow the payloads belong to. Activities started by a workflow store under
that workflow. `retrieve` gets no target, because a payload can be read by a different execution than the one that
stored it.

Driver methods block and may do I/O directly. They are called from several threads at once, so they must be thread
safe. A worker that is not fiber based must set `workflow_payload_codec_thread_pool` to run them. This driver works one
payload at a time because local disk is fast. A driver for a network store would fan out with threads. If a driver
raises, the workflow or activity task fails and is retried.

## Code

* [filesystem_storage_driver.rb](filesystem_storage_driver.rb) - the driver. It names each blob by the SHA-256 hash of
  its bytes, so storing the same bytes again on a retry writes nothing new. It writes to a temporary file and renames
  it, so a reader never sees a half-written blob. It checks the hash on read, and refuses keys that resolve outside the
  storage directory.
* [data_converter.rb](data_converter.rb) - registers the driver and sets the size threshold.
* [process_document_workflow.rb](process_document_workflow.rb) and [activities.rb](activities.rb) - an ordinary
  workflow and activities with no storage-specific code.
* [worker.rb](worker.rb) and [starter.rb](starter.rb) - both use the same data converter.
* [inspect.rb](inspect.rb) - prints what Temporal Server holds for a workflow execution, and the blobs on disk its
  references point at.

## Running this sample

To run, first see [README.md](../README.md) for prerequisites. Then, in another terminal, start the worker from this
directory:

    bundle exec ruby worker.rb

In another terminal, run the starter from this directory:

    bundle exec ruby starter.rb

The starter sends a 1 MiB document and receives about 1 MiB of extracted text back:

```
Starting workflow with a 1048590 byte document
Payloads of 32768 bytes or more are offloaded to .../external_storage/storage
Started workflow document-6216a9f9-1f2c-41ce-81ba-d20c33776b6d
Summary: 17404 lines, 165338 words, 1048590 characters
Received 1048590 bytes of extracted text

To see what the server actually stored, run:
  bundle exec ruby inspect.rb document-6216a9f9-1f2c-41ce-81ba-d20c33776b6d
```

Then run the inspect command it prints. It shows the same execution from the server's side. Each large payload is a
reference of a few hundred bytes. The small one stays inline (keys shortened here):

```
History payloads for document-6216a9f9-1f2c-41ce-81ba-d20c33776b6d:

  #1 WORKFLOW_EXECUTION_STARTED: 329 bytes on the wire (reference to 1066103 bytes in 'sample.filesystemdriver', key=v1/wf/default/ProcessDocumentWorkflow/document-.../null/sha256/31677c83...)
  #5 ACTIVITY_TASK_SCHEDULED: 361 bytes on the wire (reference to 1066103 bytes in 'sample.filesystemdriver', key=v1/wf/.../01a280a8-.../sha256/31677c83...)
  #7 ACTIVITY_TASK_COMPLETED: 361 bytes on the wire (reference to 1066023 bytes in 'sample.filesystemdriver', key=v1/wf/.../01a280a8-.../sha256/dfb0fab1...)
  #11 ACTIVITY_TASK_SCHEDULED: 361 bytes on the wire (reference to 1066023 bytes in 'sample.filesystemdriver', key=v1/wf/.../01a280a8-.../sha256/dfb0fab1...)
  #13 ACTIVITY_TASK_COMPLETED: 47 bytes on the wire (inline)
  #17 WORKFLOW_EXECUTION_COMPLETED: 361 bytes on the wire (reference to 1066159 bytes in 'sample.filesystemdriver', key=v1/wf/.../01a280a8-.../sha256/b108768b...)
```

What this shows:

* **The client and the worker share storage, not memory.** The starter wrote the blob behind event #1 and the worker
  read it. Both resolve the same directory.
* **The threshold applies to each payload.** `Summarize` returned 47 bytes at #13, so its result stayed inline. Its
  1 MiB argument at #11 was offloaded.
* **Identical bytes are stored once within a run.** #7 and #11 share a key. The extracted text was stored when the
  activity completed, and the same blob served as the next activity's argument.
* **Keys are grouped by run, but a run's folder does not hold all of its blobs.** #1 and #5 have the same hash under
  different prefixes. The starter stored the document before the run ID existed, so its key has `null` in place of the
  run ID. The worker stored it again under the real run ID. Start inputs, signals, updates, and continue-as-new inputs
  are all stored without a run ID.
* **Fetching history never resolves references.** `inspect.rb` connects without external storage and still reads every
  reference, because `fetch_history` returns payloads as the server holds them whether or not external storage is
  configured.

## Testing

The [tests](../test/external_storage) cover the driver on its own and run the workflow against a local server. The
workflow tests check that large payloads appear in history as references and that small payloads are not offloaded.

## Before using this in production

* **Prefer a published driver.** The SDK provides an
  [Amazon S3 driver](https://github.com/temporalio/sdk-ruby/tree/main/temporalio/lib/temporalio/contrib/aws/s3_driver).
* **Use shared storage.** A local directory works here only because every process runs on one machine.
* **Delete blobs yourself.** Nothing in this sample deletes them. Blobs must outlive every history that refers to them,
  including the retention period of closed executions.
* **Protect the storage.** Offloaded payloads are protected by your storage's access controls, not Temporal's. Add a
  payload codec to encrypt them first (see the [encryption](../encryption) sample).
* **Expect references in the Web UI.** History shows offloaded payloads as `ExternalStorageReference`. A
  [Codec Server](https://docs.temporal.io/production-deployment/data-encryption) can resolve them for viewing.
