# frozen_string_literal: true

require 'temporalio/workflow'
require_relative 'activities'
require_relative 'models'

module ExternalStorage
  class ProcessDocumentWorkflow < Temporalio::Workflow::Definition
    def execute(document)
      extracted_text = Temporalio::Workflow.execute_activity(
        Activities::ExtractText, document, start_to_close_timeout: 60
      )
      summary = Temporalio::Workflow.execute_activity(
        Activities::Summarize, extracted_text, start_to_close_timeout: 60
      )
      Models::ProcessingResult.new(document.name, summary, extracted_text)
    end
  end
end
