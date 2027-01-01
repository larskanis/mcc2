module Mcc2
  # definiert ein Clientfenster mit allen Einstellungen und Attributen, die für ein bestimmtes Kartenlayout benötigt werden
  class Layout
    include Fox

    # enthält die kompletten Einstellungen des Kartenlayouts
    attr_reader :layout_file

    # der Datamanager
    attr_accessor :dataman

    #---------------------------------------------------------------------------------------------------------

    # initialisiert zusätzliche Elemente im Layout-Dialog, die nicht oder schlecht im Fox-GUI-Builder erzeugt werden können
    # setzt Parameter bei Dialog-Elementen
    # definiert die Aktionen, welche bei bestimmten Ereignissen auf bestimmten Elementen des Dialogs ausgeführt werden sollen
    # ==== Parameter
    # +parent+:: parent-fx-window
    def initialize(parent, mdititle, filename: nil, xpath_changes: {}, new_file: false)
      @parent = parent
      @app = parent.app
      @mdititle = mdititle
      begin
        require "ruby-zint"
      rescue LoadError => e
        puts "Loading barcode driver failed: #{e}"
      end

      # avoid warnings to uninit values
      @preview = nil

      @undo_list = FXUndoList.new
      # Changes are recorded only after the layout file is loaded completely
      @recording = false

      close_dataman

      FXSplitter.new(parent) do |splitter1|
        @fxtabbook = FXTabBook.new(splitter1) do |tabbook|
          #         %w[SEL_MAP SEL_CONFIGURE SEL_ENTER SEL_FOCUSIN SEL_UPDATE SEL_UNGRABBED SEL_COMMAND].each{|se|
          #           tabbook.connect(Fox.const_get(se)){|sender, sel, event|
          #             puts "#{se}: #{sender}, #{sel}, #{event}"
          #           }
          #         }
          tabbook.connect(SEL_COMMAND) do |sender, sel, event|
            @layoutview.layoutview_tab_activated(event == 0)
            @printerview.printerview_tab_activated(event == 1)
            if event == 2
              # reload data when switching to dataview, because placeholder "%C" could have changed
              close_dataman
              open_dataman
            end
            @dataview.dataview_tab_activated(event == 2)
          end
          FX::TabItem.new(tabbook) do |tabitem_layoutview|
            tabitem_layoutview.text = I18n.t(:tab_layout_header, default: "&Entwurf")
            tabitem_layoutview.img = "mcc2/images/document-edit.png"
          end
          FXVerticalFrame.new(tabbook) do |frame_layoutview|
            @layoutview = Layoutview.new frame_layoutview, self
          end
          FX::TabItem.new(tabbook) do |tabitem_printerview|
            tabitem_printerview.text = I18n.t(:tab_printer_header, default: "D&rucker")
            tabitem_printerview.img = "mcc2/images/document-print.png"
          end
          FXVerticalFrame.new(tabbook) do |frame_printerview|
            @printerview = Printerview.new frame_printerview, self
          end
          FX::TabItem.new(tabbook) do |tabitem_dataview|
            tabitem_dataview.text = I18n.t(:tab_data_header, default: "Da&ten")
            tabitem_dataview.img = "mcc2/images/documentation.png"
          end
          FXVerticalFrame.new(tabbook) do |frame_dataview|
            @dataview = Dataview.new frame_dataview, self
          end
        end
        FXVerticalFrame.new(splitter1) do |frame_preview|
          @preview = Printer::Preview.new(frame_preview, self)
        end
        splitter1.setSplit(0, 400 * $gui_scale)
      end

      @parent.connect(SEL_CLOSE) do |sender, selector, data|
        if can_close?
          @preview.stop
          0 # let FOX close and delete the window
        else
          1
        end
      end

      if new_file
        create_xml(filename, xpath_changes)
      else
        load_from_xml(filename, xpath_changes)
      end

      draw_preview(true)
      set_title
    end
    #---------------------------------------------------------------------------------------------------------

    # schließt den Datenmanager
    def close_dataman
      @dataman = nil
      @current_dataman_settings = {}
    end
    #---------------------------------------------------------------------------------------------------------

    DatamanAttributes = [S_DATASOURCE, S_DATASOURCETYP, S_DATASOURCEENCODING]

    # erzeugt einen Datenmanager abhängig davon welcher Datensourcetyp im Layout definiert ist (momentan DATABASE oder CSV)
    def open_dataman
      @dataman = @layout_file.build_dataman_instance
      @dataview.dataman = @dataman

      @current_dataman_settings = DatamanAttributes.each_with_object({}) do |a, s|
        s[a] = @layout_file.get_attr_value(a)
      end
    rescue => e
      FXMessageBox.error(@parent.app, MBOX_OK, *I18n.t(:dataman_error_at_open_dataman, default: [["Fehler bei Datenverbindung", "Die Datenverbindung konnte nicht hergestellt werden.\n\n%{e}"]], e: ))
    end
    #---------------------------------------------------------------------------------------------------------

    # sollte jedesmal dann aufgerufen werden, wenn ein Attribut des Layouts geändert wurde
    # es wird das changed-Flag gesetzt und der Titel aktualisiert und die Vorschau neu gezeichnet
    def changed_attributes
      set_title

      # Any datasource related values changed? -> reopen
      if DatamanAttributes.find { |a| @current_dataman_settings[a] != @layout_file.get_attr_value(a) }
        close_dataman
        open_dataman
      end
    end

    def filename=(string)
      @layout_file.filename = string
      set_title
    end

    # aktualisiert den Titel des Layout-Fensters
    # es werden eingetragen
    # * der Dateiname des Layouts
    # * die verbunden Datenquelle (coming soon)
    # * ein Zeichen *, ob das Layout seit dem letzten Laden oder Speichern geändert wurde
    private def set_title
      @parent.title = "#{@layout_file.filename} #{@layout_file.changed? ? " *" : ""}"
      @mdititle.text = @parent.title
    end

    # speichert alle GraphicObjekte und Layout-Einstellungen im XML-File
    def store_to_xml(filename_dialog = false)
      if filename_dialog || !@layout_file.filename
        dest = @layout_file.expand_path(@layout_file.filename.to_s.empty? ? "./" : @layout_file.filename)
        fn = FXFileDialog.getSaveFilename(@parent, I18n.t(:save_layout_file_dialog_caption, default: "Speichern"), dest, "*.mcc2,*.xml", 0)
        return if fn.empty?
        unless ["mcc2", "xml"].include?(fn.split(".")[-1].downcase)
          fn = "#{fn}.mcc2"
        end
        @layout_file.filename = fn
      end
      @layout_file.save
      @undo_list.mark
      set_title
    end

    def can_close?
      return true if !@layout_file.changed?

      res = FXMessageBox.question(@parent.app, MBOX_YES_NO_CANCEL, *I18n.t(:save_layout_file_dialog_question, default: [["Datei speichern", "Datei %{filename} speichern ?"]], filename: @layout_file.filename))
      case res
      when MBOX_CLICKED_YES
        store_to_xml
        @layout_file.changed? ? false : true
      when MBOX_CLICKED_NO
        true
      when MBOX_CLICKED_CANCEL
        false
      end
    end

    # Close the window without asking to save changes
    def close
      @preview.stop
      @parent.close
    end

    # The widgets are deleted when the window is closed, but the preview or printing thread can still be running.
    # So they must use this method to access widgets. The block is not executed after closing.
    def run_on_ui_thread
      @app.runOnUiThread do
        yield unless @parent.deleted?
      end
    end

    def load_from_xml(filename, xpath_changes)
      lf = LayoutFile.load_from_xml(filename, xpath_changes)
      self.layout_file = lf
      warnings = layout_file.warnings
      unless warnings.empty?
        wa = warnings.join("\n\n")

        @parent.app.addChore do
          msg_box = FXMessageBox.new(@parent.app, I18n.t(:open_layout_file_warning, default: "Warnung beim Laden von %{filename}", filename:), wa, opts: MBOX_OK, ic: loadImage("mcc2/images/messagebox_warning.png"))
          msg_box.create
          msg_box.show(PLACEMENT_OWNER)
        end
      end
    end

    def layout_file=(layout_file)
      @recording = false
      @layout_file = layout_file
      @preview.layout_file = layout_file
      @layoutview.layout_file = layout_file
      @dataview.layout_file = layout_file
      @printerview.layout_file = layout_file
      open_dataman

      @undo_list.clear
      @undo_list.mark unless @layout_file.changed?
      @xml_snapshot = @layout_file.snapshot
      @recording = true
    end

    def selected_object_ids=(ids)
      @layoutview.selected_object_ids = ids
      @preview.selected_object_ids = ids if @preview
    end

    def create_xml(filename, xpath_changes)
      layout_file = LayoutFile.create_xml(filename, xpath_changes)
      self.layout_file = layout_file
    end

    def add_object(typ)
      @layoutview.manage_objects(ADD, typ)
    end

    def delete_selected_objects
      @layoutview.manage_objects(DELETE)
    end

    def move_selected(x, y, modifier)
      @layoutview.move_selected(x, y, modifier)
    end

    def clipboard_action(action)
      @layoutview.clipboard_action(action)
    end

    #---------------------------------------------------------------------------------------------------------

    def draw_preview_with_row row, immediately = false
      return unless @preview
      @row = row
      @preview.draw_preview immediately, @row
    end

    def draw_preview immediately = false
      return unless @preview
      @preview.draw_preview immediately, nil
    end

    def set_focus(to)
      case to
      when :preview
        @preview.set_focus(to)
      when :layout
        @fxtabbook.setCurrent(0, true)
      else
        raise "set_focus(#{to}) is not defined"
      end
    end

    def connect_filebutton_to_textfield(button, textfield, filepatterns: "*")
      button.connect(SEL_COMMAND) do
        if textfield.enabled?
          execute_filedialog_for_textfield(textfield, filepatterns: filepatterns)
        end
      end
      add_tipText_to_filedialog_for_textfield(textfield)
    end

    def add_tipText_to_filedialog_for_textfield(textfield)
      textfield.tipText += I18n.t(:filepath_textfield_tip, default: <<~EOT)
        Folgende Ersetzungszeichen können verwendet werden:
        %D  - Pfad der aktuellen Layoutdatei
        %F  - Name der aktuellen Layoutdatei ohne ".mcc2"
        %f  - Name der aktuellen Layoutdatei ohne jegliche Dateierweiterungen
        ~   - Benutzerverzeichnis
        relativer Pfad - aktuelles Verzeichnis in dem MCC2 gestartet wurde
      EOT
    end

    def execute_filedialog_for_textfield(textfield, filepatterns: "*")
      filepatterns = filepatterns.join("\n") if filepatterns.is_a?(Array)
      lds = textfield.text

      # Aktuellen File-Pattern auswählen
      if lds =~ /(\.\w+?)$/i
        ext = $1
        pat_idx = nil
        filepatterns.split("\n").each_with_index do |pat, idx|
          if pat =~ /\*#{ext}/i || pat =~ /(\(\*\))/
            pat_idx = idx
            break
          end
        end
      end

      # Aktuelles Verzeichnis auswählen (oder Default: Verzeichnis der Layoutdatei)
      dest = @layout_file.expand_path(lds.to_s.empty? ? "%D/" : lds)

      s = FXFileDialog.getOpenFilename(textfield, textfield.tipText, dest, filepatterns, pat_idx || 0)
      unless s.empty?
        s = @layout_file.shrink_path(s)
        textfield.setText(s, true)
      end
    end

    def self.set_combobox_by_data(combobox, dataval, notify = true)
      idx = -1
      if combobox.find { |text, data|
           idx += 1
           data == dataval
         }
        combobox.setCurrentItem(idx, notify)
      end
    end

    MAX_UNDO_STEPS = 200

    # Executes the block and records all changes it makes to the layout file as one step in the undo list.
    # Nothing is recorded if the block doesn't change the layout file.
    #
    # Every user visible action that modifies the layout file must be wrapped by this method.
    # Nested calls are recorded as part of the outer one.
    # ==== Parameter
    # +label+::     human readable description of the change
    # +merge_key+:: Subsequent changes with equal merge_key are merged to one step.
    #               This is to not record each single key press.
    def commit_change(label, merge_key: nil)
      return yield unless recording?

      revision = @layout_file.revision
      before = LayoutChange::State.new(@xml_snapshot, selected_object_ids)
      begin
        @recording = false
        res = yield
      ensure
        @recording = true
      end

      if @layout_file.revision != revision
        @xml_snapshot = @layout_file.snapshot
        after = LayoutChange::State.new(@xml_snapshot, selected_object_ids)
        @undo_list.add(LayoutChange.new(self, before, after, label:, merge_key:))
        @undo_list.trimCount(MAX_UNDO_STEPS)
      end
      res
    end

    def undo
      finish_undo_redo if recording? && @undo_list.undo
    end

    def redo
      finish_undo_redo if recording? && @undo_list.redo
    end

    # Description of the next undo step or nil if there's nothing to undo
    def undo_name
      @undo_list.undoName
    end

    # Description of the next redo step or nil if there's nothing to redo
    def redo_name
      @undo_list.redoName
    end

    # Called by LayoutChange to switch to another state of the layout file
    def apply_state(state)
      printer_attrs = @printerview.printer_attributes
      @xml_snapshot = state.xml_doc
      @layout_file.restore_snapshot(@xml_snapshot)

      @layoutview.refresh(state.selected_object_ids)
      @dataview.layout_file = @layout_file
      @preview.layout_file = @layout_file
      # Refreshing the printer settings is expensive, since it queries the printer driver
      @printerview.refresh if @printerview.printer_attributes != printer_attrs
      changed_attributes
    end

    # Updating the widgets while undo or redo must not be recorded as a new change
    private def recording?
      @recording && !@undo_list.busy?
    end

    private def finish_undo_redo
      # Back at the state of the last load or save?
      @layout_file.unchanged! if @undo_list.marked?
      set_title
      if @fxtabbook.current == 2
        @dataview.update_preview
      else
        draw_preview(true)
      end
    end

    private def selected_object_ids
      @layoutview.selected_object_ids.dup
    end
  end
end

# *****************************************************************************
# Main

if __FILE__ == $0

  system("ruby mcc2.rb #{ARGV}")
  exit
  lay = Layout.new(nil, nil)

  # ...........................................................
  # Test für das Erstellen einer neune XML-Datei
  lay.filename = 't:\Project\MCC2a\trunk\layouts\test1.xml'
  lay.load_from_xml
  # ...........................................................
  # Test für das Erstellen einer neune XML-Datei
  # ~ lay.create_xml

  # ~ lay.add_object(TEXTOBJECT)
  # ~ lay.add_object(BARCODEOBJECT)
  # ~ lay.add_object(PICTUREOBJECT)
  # ~ lay.add_object(TEXTOBJECT)
  # ~ lay.add_object(BARCODEOBJECT)
  # ~ lay.add_object(TEXTOBJECT)

  print lay.xml_doc
end
