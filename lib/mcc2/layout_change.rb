require "fox16"
require "fox16/undolist"

module Mcc2
  # One step in the undo/redo list of a Layout.
  #
  # It holds complete copies of the XML document before and after the change.
  # Duplicating the document takes only some microseconds and a few KB, which is much faster than diffing.
  # Subsequent changes share their common document, so that there's only one new copy per change.
  class LayoutChange < Fox::FXCommand
    # The XML documents referenced here must never be modified!
    State = Struct.new(:xml_doc, :selected_object_ids)

    # Changes with equal merge_key are merged to one undo step, when they follow each other within this time in seconds.
    MERGE_INTERVAL = 2.0

    attr_reader :after
    attr_reader :merge_key
    attr_reader :time

    # ==== Parameter
    # +before+, +after+:: State of the layout before and after the change
    # +label+::     human readable description of the change
    # +merge_key+:: identifies the kind of change, or nil if the change must not be merged with others
    def initialize(layout, before, after, label:, merge_key: nil)
      super()
      @layout = layout
      @before = before
      @after = after
      @label = label
      @merge_key = merge_key
      @time = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def undo
      @layout.apply_state(@before)
    end

    def redo
      @layout.apply_state(@after)
    end

    def undoName
      I18n.t(:undo_name, default: "Rückgängig: %{label}", label: @label)
    end

    def redoName
      I18n.t(:redo_name, default: "Wiederherstellen: %{label}", label: @label)
    end

    def canMerge?
      !@merge_key.nil?
    end

    def mergeWith(command)
      return false if @merge_key != command.merge_key || command.time - @time > MERGE_INTERVAL
      @after = command.after
      @time = command.time
      true
    end
  end
end
