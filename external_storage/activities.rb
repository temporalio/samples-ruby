# frozen_string_literal: true

require 'temporalio/activity'
require_relative 'models'

module ExternalStorage
  module Activities
    class ExtractText < Temporalio::Activity::Definition
      def execute(document)
        Temporalio::Activity::Context.current.logger.info(
          "Extracting text from #{document.name} (#{document.content.bytesize} bytes)"
        )
        document.content.lines.map(&:strip).reject(&:empty?).join("\n")
      end
    end

    class Summarize < Temporalio::Activity::Definition
      def execute(text)
        "#{text.lines.size} lines, #{text.split.size} words, #{text.size} characters"
      end
    end
  end
end
