# External Storage

> **NOTE**: External storage is **Experimental**. The API may change in the future.

External storage writes payloads at or above a size threshold to storage you control and puts a small reference in
workflow history instead. This sample uses a custom [storage driver](filesystem_storage_driver.rb) that keeps payloads
on the local filesystem, with a 32 KiB threshold set in [data_converter.rb](data_converter.rb). The client and the
worker must both use this data converter. The workflow and activities have no storage-specific code.

A driver subclasses `Temporalio::Converters::StorageDriver` and implements `name`, `type`, `store`, and `retrieve`.
`store` returns one claim per payload. The claim is recorded in history and is what `retrieve` uses to find the payload.

To run, first see [README.md](../README.md) for prerequisites. Then, in another terminal, start the worker from this
directory:

    bundle exec ruby worker.rb

In another terminal, start a workflow with a 1 MiB document:

    bundle exec ruby starter.rb

Then run the `inspect.rb` command the starter prints to see what the server stored (keys shortened):

```
  #1 WORKFLOW_EXECUTION_STARTED: 329 bytes on the wire (reference to 1066103 bytes in 'sample.filesystemdriver', key=v1/wf/.../null/sha256/31677c83...)
  #5 ACTIVITY_TASK_SCHEDULED: 361 bytes on the wire (reference to 1066103 bytes in 'sample.filesystemdriver', key=v1/wf/.../01a280a8-.../sha256/31677c83...)
  #7 ACTIVITY_TASK_COMPLETED: 361 bytes on the wire (reference to 1066023 bytes in 'sample.filesystemdriver', key=v1/wf/.../01a280a8-.../sha256/dfb0fab1...)
  #11 ACTIVITY_TASK_SCHEDULED: 361 bytes on the wire (reference to 1066023 bytes in 'sample.filesystemdriver', key=v1/wf/.../01a280a8-.../sha256/dfb0fab1...)
  #13 ACTIVITY_TASK_COMPLETED: 47 bytes on the wire (inline)
  #17 WORKFLOW_EXECUTION_COMPLETED: 361 bytes on the wire (reference to 1066159 bytes in 'sample.filesystemdriver', key=v1/wf/.../01a280a8-.../sha256/b108768b...)
```

* Large payloads become references of a few hundred bytes. The small result at #13 stays inline.
* #1 has `null` in place of the run ID because the starter stored it before the run existed. Start inputs, signals,
  updates, and continue-as-new inputs are stored this way, so a run's folder does not hold all of its blobs.
* Fetching history never resolves references, whether or not external storage is configured.

For production, use a shared store such as the SDK's
[Amazon S3 driver](https://github.com/temporalio/sdk-ruby/tree/main/temporalio/lib/temporalio/contrib/aws/s3_driver)
rather than a local directory.
