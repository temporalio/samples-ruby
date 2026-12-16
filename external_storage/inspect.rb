# frozen_string_literal: true

require 'temporalio/api'
require 'temporalio/api/sdk/v1/external_storage'
require 'temporalio/client'
require 'temporalio/env_config'
require_relative 'data_converter'

REFERENCE_ENCODING = 'json/protobuf'
REFERENCE_MESSAGE_TYPE = 'temporal.api.sdk.v1.ExternalStorageReference'

def collect_payloads(message, found = [])
  return found unless message.class.respond_to?(:descriptor)
  return found << message if message.is_a?(Temporalio::Api::Common::V1::Payload)

  message.class.descriptor.each do |field|
    next unless field.type == :message

    value = message[field.name]
    children = case value
               when Google::Protobuf::RepeatedField then value.to_a
               when Google::Protobuf::Map then value.values
               else [value]
               end
    children.each { |child| collect_payloads(child, found) }
  end
  found
end

def read_reference(payload)
  return nil unless payload.metadata['encoding'] == REFERENCE_ENCODING &&
                    payload.metadata['messageType'] == REFERENCE_MESSAGE_TYPE

  Temporalio::Api::Sdk::V1::ExternalStorageReference.decode_json(payload.data, ignore_unknown_fields: true)
end

workflow_id = ARGV[0] or abort('Usage: bundle exec ruby inspect.rb <workflow-id>')

args, kwargs = Temporalio::EnvConfig::ClientConfig.load_client_connect_options
args[0] ||= 'localhost:7233'
args[1] ||= 'default'
client = Temporalio::Client.connect(*args, **kwargs)

referenced_keys = []
puts "History payloads for #{workflow_id}:"
puts
client.workflow_handle(workflow_id).fetch_history.events.each do |event|
  event_type = event.event_type.to_s.delete_prefix('EVENT_TYPE_')
  collect_payloads(event).each do |payload|
    reference = read_reference(payload)
    detail = if reference
               key = reference.claim_data['key']
               referenced_keys << key
               original_size = payload.external_payloads.first&.size_bytes || '?'
               "reference to #{original_size} bytes in '#{reference.driver_name}', key=#{key}"
             else
               'inline'
             end
    puts "  ##{event.event_id} #{event_type}: #{payload.data.bytesize} bytes on the wire (#{detail})"
  end
end

puts
puts "Blobs under #{ExternalStorage::STORAGE_ROOT}:"
puts
total = 0
referenced_keys.uniq.sort.each do |key|
  size = File.size(File.join(ExternalStorage::STORAGE_ROOT, key))
  total += size
  puts "  #{size} bytes  #{key}"
end
puts
puts "#{referenced_keys.uniq.size} blob(s), #{total} bytes total"
