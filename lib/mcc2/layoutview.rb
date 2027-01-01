module Mcc2
  require "mcc2/layoutview_dlg"

  class Layoutview
    include Fox
    include FxHelpers

    JobSetupObjID = -1
    DRAG_TYPE_NAME = "application/x-mcc2+xml"

    # initialisiert zusätzliche Elemente im Layout-Dialog, die nicht oder schlecht im Fox-GUI-Builder erzeugt werden können
    # setzt Parameter bei Dialog-Elementen
    # definiert die Aktionen, welche bei bestimmten Ereignissen auf bestimmten Elementen des Dialogs ausgeführt werden sollen
    # ==== Parameter
    # +parent+:: ??
    def initialize(parent, layout)
      @layout = layout
      @parent = parent
      @layout_file = nil
      @selected_object_ids = []
      @edited_textfield = nil

      @lf = Dialogbox_layoutview.new parent
      @lf.splitter_layoutview.reparent parent, nil
      @lf.dialogbox_layoutview.close
      columns = I18n.t(:columns_object_list, default:
             [[["Name", 160],
               ["Typ", 100],
               ]])
      columns.each do |name, width|
        @lf.iconlist_objects.appendHeader(name, nil, width * $gui_scale)
      end

      @default_back_color = @lf.textfield_data.backColor
      @default_text_color = @lf.textfield_data.textColor

      @lf.splitter_layoutview.setSplit(0, 250 * $gui_scale)
      @lf.splitter12.setSplit(0, 70 * $gui_scale)

      # .............................................................................................
      # die Aktionen definieren, die ausgeführt werden, wenn am Layout irgend etwas gearbeitet wird

      # die Buttons für das Ändern der Objektreihenfolge
      @lf.button_up.connect(SEL_COMMAND) { object_move_up_down(UP) }
      @lf.button_down.connect(SEL_COMMAND) { object_move_up_down(DOWN) }

      @text_field_trigger = SEL_CHANGED
      #      text_field_trigger = SEL_CHANGED # geht sehr langsam und macht bei Barcode und Bild Probleme

      # Objektliste
      @lf.iconlist_objects.connect(SEL_SELECTED) { object_selected }
      @lf.iconlist_objects.connect(SEL_DESELECTED) { object_selected }

      # die allgemeinen Objektattribute
      @lf.textfield_name.connect(SEL_COMMAND) { obj_attr_changed(GOA_NAME, @lf.textfield_name.text) }

      # die Daten-Attribute
      @lf.textfield_data_non_text.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_DATA) }
      @lf.textfield_data_non_text.connect(SEL_COMMAND) { |sender, sel, event| textfield_exit(sender, GOA_DATA) }
      @lf.textfield_data.connect(SEL_CHANGED) { |sender, sel, event| textfield_exit(sender, GOA_DATA) }
      @lf.textfield_sample_data.connect(SEL_CHANGED) { |sender, sel, event| textfield_exit(sender, GOA_SAMPLE_DATA) }
      @lf.checkbutton_data_from_sample.connect(SEL_COMMAND) do
        enable_fxtext( @lf.textfield_data, !@lf.checkbutton_data_from_sample.checked?)
        enable_fxtext( @lf.textfield_data_non_text, !@lf.checkbutton_data_from_sample.checked?)
        obj_attr_changed(GOA_DATA_FROM_SAMPLE, @lf.checkbutton_data_from_sample.state)
      end

      # die Font-Attribute
      @lf.textfield_text_color.connect(SEL_COMMAND) { |sender, sel, event| textfield_exit(sender, GOA_FONT_COLOR) }
      @lf.button_text_color.connect(SEL_COMMAND) { text_color_dialog(@lf.textfield_text_color) }
      @lf.radiomutex_justify.on_event_selected do |r|
        v = if r==@lf.radiobutton_just_l then S_JUST_LEFT
        elsif r==@lf.radiobutton_just_m then S_JUST_MID
        elsif r==@lf.radiobutton_just_r then S_JUST_RIGHT
        end
        obj_attr_changed(GOA_JUSTIFICATION, v)
      end

      # die Positions-Attribute
      @lf.textfield_x.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_X) }
      @lf.textfield_y.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_Y) }
      @lf.textfield_width.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_WIDTH) }
      @lf.textfield_height.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_HEIGHT) }
      @lf.textfield_rotation.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_ROTATION) }

      # die Textfelder für die allgemeine Layoutoptionen
      @lf.textfield_x_offset.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, S_X_OFFSET) }
      @lf.textfield_y_offset.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, S_Y_OFFSET) }
      @lf.textfield_page_width.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, S_WIDTH) }
      @lf.textfield_page_height.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, S_HEIGHT) }
      l = @lf.combobox_datasource_typ
      l.clearItems
      l.appendItem(I18n.t(:datasource_type_none, default: "keine Daten - statisches Layout"), NONE)
      l.appendItem(I18n.t(:datasource_type_csv, default: "CSV-Datei"), CSV)
      l.appendItem(I18n.t(:datasource_type_dbf, default: "DBF-Datei"), DBF)
      l.appendItem(I18n.t(:datasource_type_database, default: "Datenbank"), DATABASE)
      l.connect(SEL_COMMAND) do
        value = @lf.combobox_datasource_typ.getItemData(@lf.combobox_datasource_typ.currentItem)
        attr_changed(S_DATASOURCETYP, value)
      end

      l = @lf.combobox_datasource_encoding
      l.clearItems
      VALID_ENCODINGS.each { |enc| l.appendItem(enc, enc) }
      l.connect(SEL_COMMAND) do
        value = @lf.combobox_datasource_encoding.getItemData(@lf.combobox_datasource_encoding.currentItem)
        attr_changed(S_DATASOURCEENCODING, value)
      end

      # die Auswahl auf welche Seite das Objekt soll
      @lf.spinner_seiten_nr.connect(SEL_COMMAND) { obj_attr_changed(GOA_PAGE_NR, @lf.spinner_seiten_nr.value - 1, merge: true) }
      @lf.spinner_seiten_nr.range = (1..999)
      @lf.spinner_layer.connect(SEL_COMMAND) { obj_attr_changed(GOA_LAYER, @lf.spinner_layer.value, merge: true) }
      @lf.spinner_image_page.connect(SEL_COMMAND) { obj_attr_changed(GOA_IMAGE_PAGE, @lf.spinner_image_page.value, merge: true) }
      @lf.spinner_image_page.range = (1..999)

      # der Checkbutton für die Einstellung Simplex/Duplex
      @lf.checkbutton_duplex.connect(SEL_COMMAND) { |sender, sel, event| change_chkbtn(sender, S_DUPLEX) }
      @lf.checkbutton_flip_front.connect(SEL_COMMAND) { |sender, sel, event| change_chkbtn(sender, S_FRONT_FLIP) }
      @lf.checkbutton_flop_front.connect(SEL_COMMAND) { |sender, sel, event| change_chkbtn(sender, S_FRONT_FLOP) }
      @lf.checkbutton_flip_back.connect(SEL_COMMAND) { |sender, sel, event| change_chkbtn(sender, S_BACK_FLIP) }
      @lf.checkbutton_flop_back.connect(SEL_COMMAND) { |sender, sel, event| change_chkbtn(sender, S_BACK_FLOP) }

      # der Button auf den Objektattributen, mit dem die Daten erweitert bearbeitet werden können (Variablen aus der Datenquelle verwenden usw.)
      @lf.menubutton_enhanced_data_edit.connect(SEL_LEFTBUTTONPRESS) { variable_insertion_button_clicked(@lf.menubutton_enhanced_data_edit, @lf.textfield_data_non_text) }
      @lf.menubutton_enhanced_data_text_edit.connect(SEL_LEFTBUTTONPRESS) { variable_insertion_button_clicked(@lf.menubutton_enhanced_data_text_edit, @lf.textfield_data) }
      @lf.menubutton_insert_style_into_data.connect(SEL_LEFTBUTTONPRESS) { data_edit_text_style(@lf.menubutton_insert_style_into_data, @lf.textfield_data) }
      @lf.menubutton_insert_style_into_sample_data.connect(SEL_LEFTBUTTONPRESS) { data_edit_text_style(@lf.menubutton_insert_style_into_sample_data, @lf.textfield_sample_data) }

      @lf.menubutton_sample_data.connect(SEL_LEFTBUTTONPRESS) { button_sample_data }
      @layout.add_tipText_to_filedialog_for_textfield(@lf.textfield_sample_data)

      # die Listbox zum Auswählen der Schriftart
      @lf.listbox_fonts.connect(SEL_COMMAND) { |sender, sel, event| sel_list_box_changed(sender) }
      @lf.textfield_font_file.connect(SEL_COMMAND) { |sender, sel, event| textfield_exit(sender, GOA_FONT_FILE) }
      @layout.connect_filebutton_to_textfield(@lf.button_fontfile_select, @lf.textfield_font_file,
        filepatterns: ["Truetype/Opentype font (*.ttf,*.otf)", "PS-type1 font (*.pfb)", "All Files (*)"])
      @lf.textfield_fontsize.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_FONT_HEIGHT) }
      @lf.textfield_line_spacing.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_LINE_SPACING) }

      # der Checkbuttons für die Einstellung, ob Magnestreifen, Kontaktchip und Kontaktlos personalisiert werden sollen
      @lf.checkbutton_contactless.connect(SEL_COMMAND) { |sender, sel, event| change_chkbtn(sender, S_CONTACTLESS) }
      @lf.checkbutton_contact.connect(SEL_COMMAND) { |sender, sel, event| change_chkbtn(sender, S_CONTACT) }
      @lf.checkbutton_magstripe.connect(SEL_COMMAND) { |sender, sel, event| change_chkbtn(sender, S_MAGSTRIPE) }

      @lf.textfield_box_fill_color.connect(SEL_COMMAND) { |sender, sel, event| textfield_exit(sender, GOA_FILL_COLOR) }
      @lf.button_box_fill_color.connect(SEL_COMMAND) { text_color_dialog(@lf.textfield_box_fill_color) }
      @lf.textfield_box_border_color.connect(SEL_COMMAND) { |sender, sel, event| textfield_exit(sender, GOA_BORDER_COLOR) }
      @lf.button_box_border_color.connect(SEL_COMMAND) { text_color_dialog(@lf.textfield_box_border_color) }
      @lf.textfield_box_border_width.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_BORDER_WIDTH) }
      @lf.textfield_box_corner_radius.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_CORNER_RADIUS) }

      # die Checkbuttons für das Löschen und Kopieren von Graphik-Objekten
      @lf.button_copy.enabled = false
      @lf.button_copy.connect(SEL_COMMAND) { manage_objects(COPY) }
      @lf.button_delete.enabled = false
      @lf.button_delete.connect(SEL_COMMAND) { manage_objects(DELETE) }
      @lf.button_move_up.connect(SEL_COMMAND) {|sender, sel, event| move_selected(0, -1) }
      @lf.button_move_down.connect(SEL_COMMAND) {|sender, sel, event| move_selected(0, 1) }
      @lf.button_move_left.connect(SEL_COMMAND) {|sender, sel, event| move_selected(-1, 0) }
      @lf.button_move_right.connect(SEL_COMMAND) {|sender, sel, event| move_selected(1, 0) }

      # die Textfelder für die Magnetstreifenattribute
      @lf.textfield_spur1.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, S_MSSPUR1) }
      @lf.textfield_spur2.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, S_MSSPUR2) }
      @lf.textfield_spur3.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, S_MSSPUR3) }

      @barcodes = if Object.const_defined?(:Zint)
        [
          :Aztec,
          :C25inter,
          :C25standard,
          :Codabar,
          :CodablockF,
          :Code11,
          :Code128,
          :Code128AB,
          :Code128B,
          :Code16k,
          :Code32,
          :Code39,
          :Code49,
          :Code93,
          :CodeOne,
          :DataMatrix,
          :DotCode,
          :Ean128,
          :Ean14,
          :Eanx,
          :EanxChk,
          :Excode39,
          :Gs1_128,
          :C25inter,
          :MaxiCode,
          :MicroPdf417,
          :MicroQr,
          :Pdf417,
          :Pdf417comp,
          :Pdf417trunc,
          :Qr,
          :UpcA,
          :UpcAChk,
          :UpcE,
          :UpcEChk
        ]
      else
        []
      end
      @lf.listbox_barcode_typ.connect(SEL_COMMAND) { |sender, sel, event| sel_list_box_changed(sender) }
      [1, 2, 3].each do |optx|
        @lf.send("spinner_barcode_option_#{optx}").connect(SEL_COMMAND) do
          obj_attr_changed(Mcc2.const_get("GOA_BARCODE_OPTION_#{optx}"), @lf.send("spinner_barcode_option_#{optx}").value, merge: true)
        end
      end
      @lf.spinner_barcode_height.connect(SEL_COMMAND) { obj_attr_changed(GOA_BARCODE_HEIGHT, @lf.spinner_barcode_height.value, merge: true) }
      @lf.checkbutton_barcode_optimized.connect(SEL_COMMAND) { obj_attr_changed(GOA_BARCODE_OPTIMIZED, @lf.checkbutton_barcode_optimized.checked?) }
      @lf.checkbutton_justify.connect(SEL_COMMAND) { obj_attr_changed(GOA_JUSTIFICATION_BLOCK, @lf.checkbutton_justify.checked?) }

      # Register the drag type for copy and paste by the clipboard
      @drag_type = @parent.app.registerDragType(DRAG_TYPE_NAME)
      # Handle request for DND data
      @parent.connect(SEL_CLIPBOARD_REQUEST) do |sender, sel, event|
        @parent.setDNDData(FROM_CLIPBOARD, @drag_type, @clipboard_xml_frag) if event.target == @drag_type
      end

      create_chipparam_fields

      fill_objectlist
      object_selection_changed
    end

    def enable_fxtext(fxtext, enabled=true)
      fxtext.enabled = enabled
      if enabled
        fxtext.backColor = @default_back_color
        fxtext.textColor = @default_text_color
      else
        fxtext.backColor = @parent.backColor # Match the parent window's gray background (baseColor)
        fxtext.textColor = FXRGB(128, 128, 128) # Muted gray text
      end
    end

    # erzeugt Textfelder für die Eingabe der Chip-Parameter
    # erzeugt so viele Felder, wie in der Methode anz_params der Klasse Chip definiert sind
    # erzeugt ein Array, in welchem alle Felder gespeichert sind
    def create_chipparam_fields
      @chipparam_textfields = []

      scrl_w = FX::ScrollWindow.new(@lf.verticalframe_chip, LAYOUT_FILL_X | LAYOUT_FILL_Y)
      matrix_chipparams = FX::Matrix.new(scrl_w, LAYOUT_FILL_X | LAYOUT_FILL_Y) do |w|
        @matrix3 = w
        w.wdg_name = "matrix_xyz"
        w.numRows = 4
        w.numColumns = 2
        w.width = 650 * $gui_scale
        w.y = 2
        w.height = 0
        w.matrixStyle = MATRIX_BY_COLUMNS | LAYOUT_FILL_X | LAYOUT_FILL_Y
        w.x = 2
      end

      (0...CHIPPARAM_FIELD_COUNT).each do |i|
        FX::Label.new(matrix_chipparams) do |w|
          w.wdg_name = "label_chipparam_#{i}"
          w.text = I18n.t(:chipparam_label, default: "Parameter %{i}", i: i+1)
          w.font = FX::Font.new.from_s("Helvetica|80|40|5|0|0|0").to_FXFont
        end
        tf = FX::TextField.new(matrix_chipparams, LAYOUT_FILL_X) do |w|
          w.textFieldTextStyle = LAYOUT_FILL_X
          w.wdg_name = "textfield_chipparam_#{i}"
          w.font = FX::Font.new.from_s("Helvetica|80|40|5|0|0|0").to_FXFont
          w.numColumns = 40
        end
        tf.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, S_CHIPPARAMS) }
        @chipparam_textfields << tf
      end
    end

    def layoutview_tab_activated(active = true)
      draw_preview if active
    end

    def layout_file= file
      @layout_file = file
      fill_widgets
      draw_preview(true)
    end

    # Update all widgets after undo or redo
    # ==== Parameter
    # +object_ids+:: the objects to be selected
    def refresh(object_ids)
      tab = @lf.tabbook_objectattributes.current if object_ids == @selected_object_ids
      # Setting the text moves the cursor, which is annoying when the user is just typing there.
      # Don't use FXApp#focusWindow here, since it can access freed widgets after another layout was closed.
      cursor_pos = @edited_textfield.cursorPos if @edited_textfield&.hasFocus?

      fill_widgets
      @layout.selected_object_ids = object_ids.dup

      @lf.tabbook_objectattributes.current = tab if tab
      @edited_textfield.cursorPos = [cursor_pos, @edited_textfield.text.bytesize].min if cursor_pos
    end

    private def fill_widgets
      # füllt die Liste mit der Übersicht über die graphischen Objekte
      fill_objectlist

      # die allgemeinen Layout-Attribute
      fill_layout_attr_tab

      # die Chip-Attribute
      chip = @layout_file.chip_object
      chip.params.each_with_index do |param, idx|
        @chipparam_textfields[idx].text = param
      end

      # die Magnetstreifenattribute
      mag_attrs = @layout_file.magstripe_object
      @lf.textfield_spur1.text = mag_attrs[S_MSSPUR1]
      @lf.textfield_spur2.text = mag_attrs[S_MSSPUR2]
      @lf.textfield_spur3.text = mag_attrs[S_MSSPUR3]
    end

    def data_edit_text_style(menubutton, textfield)
      menupane = menubutton.menu
      menupane.each_child { |ch| menupane.removeChild(ch) }
      styles = @layout_file.sorted_graphic_object_list.select{|go| go.is_a?(LayoutObject::TextStyle) }
      styles.each do |style|
        col = style[GOA_NAME]
        FXMenuCommand.new(menupane, col).connect(SEL_COMMAND) do
          text = textfield.text
          if textfield.hasSelection?
            text.bytesplice(textfield.selEndPos, 0, "{#}")
            text.bytesplice(textfield.selStartPos, 0, "{##{col}}")
          else
            text.bytesplice(textfield.cursorPos, 0, "{##{col}}")
          end
          textfield.setText(text, true)
        end
      end
      menupane.create
      menupane.resize(menupane.getDefaultWidth, menupane.getDefaultHeight)
      menubutton.handle(menubutton, Fox.FXSEL(Fox::SEL_COMMAND, Fox::FXMenuButton::ID_POST), nil)
    end

    def button_sample_data
      typ = @layout_file.get_object_by_id(@selected_object_ids.last, GOA_TYP)
      if [PICTUREOBJECT, EMBEDOBJECT].include?(typ)
        @layout.execute_filedialog_for_textfield(@lf.textfield_sample_data, filepatterns: "*")
      end
    end

    # die Reaktion, wenn der Status eines Checkbuttons geänderrt wurde
    # setzt das changed-Flag
    # ==== Parameter
    # +sender+::    das Objekt, welches das Ereignis gesendet hat
    # +attr_name+:: der Name des Attributs
    def change_chkbtn(sender, attr_name)
      attr_changed(attr_name, sender.state.to_s)
    end
    #---------------------------------------------------------------------------------------------------------

    # mit dieser Methode kann ein Objekt in der Liste der Objekte nach oben oder unten verschoben werden
    # die Position hat einen Einfluss auf das Druckbild, wird zum Beispiel ein Bild gedruckt werden Objekte,
    # die weiter oben stehen, hinter diesem Bild gedruckt
    # ==== Parameter
    # +dest+:: die Richtung (UP, oder DOWN)
    def object_move_up_down(dest)
      @layout.commit_change(I18n.t(:undo_reorder_objects, default: "Reihenfolge ändern")) do
        reorder_selected_objects(dest)
      end
    end

    private def reorder_selected_objects(dest)
      # erst einmal eine sortierte Liste aller ID's der Grafikobjekte holen
      obj_arr = @layout_file.sorted_id_list

      # die Positionen in dieser Liste ermitteln und von oben nach unten abarbeiten
      positions = @selected_object_ids.map do |object_id|
        obj_arr.index(object_id)
      end.sort
      # bzw. von unten nach oben, wenn Objekte nach unten geschoben werden
      positions.reverse! if dest == DOWN

      positions.each do |pos|
        # dann das entsprechende Objekt mit dem nächstgelegenen tauschen
        if dest == UP
          obj_arr[pos], obj_arr[pos - 1] = obj_arr[pos - 1], obj_arr[pos]
        elsif dest == DOWN
          obj_arr[pos], obj_arr[pos + 1] = obj_arr[pos + 1], obj_arr[pos]
        end
      end

      # Nun im XML reindexieren
      @layout_file.reorder_id_list(obj_arr)

      # changed-Flag setzen
      changed_attributes

      # Objekt-Liste aktualisieren
      currentItem = @lf.iconlist_objects.currentItem
      selected_items = @lf.iconlist_objects.map.with_index.select { |i, x| i.selected? }.map(&:last)
      fill_objectlist
      @selected_object_ids = []

      # Cursor in Liste setzen
      notify = true
      if currentItem > 1 && dest == UP
        @lf.iconlist_objects.setCurrentItem(currentItem - 1, notify)
        selected_items.each do |idx|
          @lf.iconlist_objects.selectItem(idx - 1, notify)
        end
      elsif currentItem > 0 && currentItem < @lf.iconlist_objects.numItems && dest == DOWN
        @lf.iconlist_objects.setCurrentItem(currentItem + 1, notify)
        selected_items.each do |idx|
          @lf.iconlist_objects.selectItem(idx + 1, notify)
        end
      end
    end

    # öffnet einen Dialog, mit dem die Textfarbe gewählt werden kann und
    # trägt diese in das Textfeld für die Farbangabe ein
    # zeichnet anschließend die Vorschau neu
    def text_color_dialog(textfield)
      cdlg = FXColorDialog.new(@parent, I18n.t(:text_color_dialog_caption, default: "Textfarbe"))
      if cdlg.execute > 0 && textfield.text != cdlg.rgba
        s = cdlg.rgba.to_i.to_s(16)
        textfield.setText([s[6, 2], s[4, 2], s[2, 2], s[0, 2]].join, true)
      end
    end

    def attr_changed(attr, value, base: S_LAYOUT, merge: false)
      label = I18n.t(:undo_layout_property, default: "Layout-Einstellung ändern")
      @layout.commit_change(label, merge_key: merge ? [base, attr] : nil) do
        changed_attributes if @layout_file.set_attr_value(attr, value, base)
      end
    end

    def obj_attr_changed(attr, value, merge: false)
      label = I18n.t(:undo_object_property, default: "Objekteigenschaft ändern")
      @layout.commit_change(label, merge_key: merge ? [@selected_object_ids.dup, attr] : nil) do
        if @layout_file.set_object_by_ids(@selected_object_ids, attr, value.to_s)
          changed_attributes
          fill_objectlist if [GOA_NAME, GOA_TYP].include?(attr)
        end
      end
    end
    #---------------------------------------------------------------------------------------------------------

    # händelt für bestimmte Textfelder das Eintragen des Textes in das jeweilige Attribut in der XML-Struktur
    # setzt das changed-Flag
    # ==== Parameter
    # +sender+::    das Objekt, welches das Ereignis gesendet hat
    # +attr_name+:: der Name des Attributs
    def textfield_exit(sender, attr_name)
      @edited_textfield = sender
      if attr_name == S_CHIPPARAMS
        # aus dem Namen des Textfeldes die ID ermitteln (sind durchnummeriert)
        id = sender.wdg_name.split("_")[-1].to_i

        # den entsprechenden Parameter suchen
        attr_changed("#{S_PARAM}_#{id + 1}", sender.text, base: S_CHIP, merge: true)
      elsif [S_X_OFFSET, S_Y_OFFSET, S_WIDTH, S_HEIGHT].include?(attr_name)
        attr_changed(attr_name, sender.text, merge: true)
      elsif [S_MSSPUR1, S_MSSPUR2, S_MSSPUR3].include?(attr_name)
        attr_changed(attr_name, sender.text, base: S_MAGSTRIPEPARAMS, merge: true)
      else
        # in diesem Zweig werden alle Graphik-Objekte bearbeitet
        obj_attr_changed(attr_name, sender.text, merge: true)
      end
    end

    # deaktivieren der Anzeige der Objektattribute, wenn kein Objekt selektiert ist
    def activate_object_tabs(on = true)
      @lf.tabitem_object.shown = on
      @lf.tabitem_posit.shown = on
      @lf.tabitem_font.shown = on
      @lf.tabitem_barcode.shown = on
      @lf.tabitem_box.shown = on
    end

    def activate_job_tabs(on = true)
      @lf.tabitem_allgemein.shown = on
      @lf.tabitem_chip.shown = on
      @lf.tabitem_magstripe.shown = on
    end

    # deaktiviert die Buttons für das Verschieben der Objekte in der Objektliste (zum Beispiel, wenn kein Objekt selektiert ist)
    def activate_up_down(on = true)
      @lf.button_up.enabled = on
      @lf.button_down.enabled = on
    end

    def activate_copy_delete(on = true)
      @lf.button_copy.enabled = on
      @lf.button_delete.enabled = on
      @lf.button_move_up.enabled = on
      @lf.button_move_down.enabled = on
      @lf.button_move_left.enabled = on
      @lf.button_move_right.enabled = on
    end

    def object_selected
      item_ids = @lf.iconlist_objects.select { |i| i.selected? }.map { |i| i.data }
      @layout.selected_object_ids = item_ids
    end

    attr_reader :selected_object_ids
    def selected_object_ids=(ids)
      @selected_object_ids = ids
      object_selection_changed
    end

    # wenn in der Objektliste ein anderes Objekt selektiert wird, dann werden mit dieser Methode die Anzeigen aktualisiert,
    # z.Bsp, nur die Tabs aktiviert, die zum Objekttyp passen, usw.
    def object_selection_changed
      if @selected_object_ids.empty?
        # No object selected
        activate_object_tabs(false)
        activate_up_down(false)
        activate_copy_delete(false)
        @lf.iconlist_objects.killSelection

      elsif @selected_object_ids == [JobSetupObjID]
        # Job-Setup selected
        activate_job_tabs
        @lf.tabbook_objectattributes.current = 0

      else
        # Graphic object selected
        pos = @lf.iconlist_objects.findItemByData(@selected_object_ids.last)
        @lf.iconlist_objects.setCurrentItem(pos) if @lf.iconlist_objects.currentItem == -1
        @lf.iconlist_objects.makeItemVisible(pos)
        @lf.iconlist_objects.killSelection
        @selected_object_ids.each do |id|
          pos = @lf.iconlist_objects.findItemByData(id)
          @lf.iconlist_objects.selectItem(pos)
        end

        # erst einmal alle Objekt-Tabs deaktivieren, damit sicher gestellt ist, dass nur die Objekt-typischen angezeigt werden
        activate_object_tabs(false)
        activate_job_tabs(false)
        activate_copy_delete

        # die Buttons für das Ändern der Reihenfolge aktivieren
        positions = @selected_object_ids.map { |id| @lf.iconlist_objects.findItemByData(id) }
        @lf.button_up.enabled = positions.all? { |po| po > 1 }
        num_objects = @layout_file.sorted_id_list.length
        @lf.button_down.enabled = positions.all? { |po| po < num_objects }

        obj = @layout_file.find_graphic_object_by_id(@selected_object_ids.last)

        @lf.tabitem_object.shown = true
        # Daten-Attribute
        @lf.textfield_name.text = obj[GOA_NAME]

        # allgemeine Attribute auslesen
        if [BARCODEOBJECT, TEXTOBJECT, PICTUREOBJECT, EMBEDOBJECT, BOXOBJECT].include?(obj[GOA_TYP])
          @lf.tabitem_posit.shown = true

          # Positionsattribute
          @lf.textfield_x.text = obj[GOA_X]
          @lf.textfield_y.text = obj[GOA_Y]
          @lf.textfield_width.text = obj[GOA_WIDTH]
          @lf.textfield_height.text = obj[GOA_HEIGHT]
          @lf.textfield_rotation.text = obj[GOA_ROTATION]
          @lf.textfield_rotation.text = obj[GOA_ROTATION]
          @lf.spinner_seiten_nr.value = obj[GOA_PAGE_NR].to_i + 1
          @lf.spinner_layer.value = obj[GOA_LAYER].to_i
        end

        # Typ-spezifische Attribute auslesen
        if [BARCODEOBJECT, TEXTOBJECT, PICTUREOBJECT, EMBEDOBJECT].include?(obj[GOA_TYP])
          @lf.textfield_sample_data.text = obj[GOA_SAMPLE_DATA]
          @lf.textfield_data.text = obj[GOA_DATA]
          @lf.textfield_data_non_text.text = obj[GOA_DATA]
          @lf.checkbutton_data_from_sample.state = obj[GOA_DATA_FROM_SAMPLE] == S_TRUE
          enable_fxtext( @lf.textfield_data, !@lf.checkbutton_data_from_sample.checked?)
          enable_fxtext( @lf.textfield_data_non_text, !@lf.checkbutton_data_from_sample.checked?)
        end

        # Attribute, die Barcode und Texte haben
        if [TEXTOBJECT, BARCODEOBJECT, TEXTSTYLE].include?(obj[GOA_TYP])
          @lf.tabitem_font.shown = true
          @lf.textfield_text_color.text = obj[GOA_FONT_COLOR]

          # den Radiobutton der Ausrichtung setzen
          @lf.radiobutton_just_l.state = false
          @lf.radiobutton_just_m.state = false
          @lf.radiobutton_just_r.state = false
          case obj[GOA_JUSTIFICATION]
          when S_JUST_LEFT
            @lf.radiobutton_just_l.state = true
          when S_JUST_MID
            @lf.radiobutton_just_m.state = true
          when S_JUST_RIGHT
            @lf.radiobutton_just_r.state = true
          end

          fill_font_list
          fill_font_fields(obj)
        end

        # Attribute, die nur Texte haben
        if obj[GOA_TYP] == TEXTOBJECT
          @lf.radiomutex_justify.shown = true
          @lf.checkbutton_justify.shown = true
          @lf.textfield_line_spacing.shown = true
          @lf.checkbutton_justify.setCheck(obj[GOA_JUSTIFICATION_BLOCK] == "true")

          data_block_shown
        end

        if obj[GOA_TYP] == TEXTSTYLE
          @lf.radiomutex_justify.shown = false
          @lf.checkbutton_justify.shown = false
          @lf.textfield_line_spacing.shown = false
          @lf.textfield_text_color.text = obj[GOA_FONT_COLOR]
          @lf.tabitem_box.recalc
          no_data_shown
        end

        # Attribute, die nur Barcodes haben
        if obj[GOA_TYP] == BARCODEOBJECT
          @lf.radiomutex_justify.shown = true
          @lf.checkbutton_justify.shown = false
          @lf.textfield_line_spacing.shown = false
          @lf.tabitem_barcode.shown = true
          [1, 2, 3].each do |optx|
            @lf.send("spinner_barcode_option_#{optx}").value = obj[Mcc2.const_get("GOA_BARCODE_OPTION_#{optx}")].to_i
          end
          @lf.spinner_barcode_height.value = obj[GOA_BARCODE_HEIGHT].to_f
          @lf.checkbutton_barcode_optimized.setCheck(obj[GOA_BARCODE_OPTIMIZED] == "true")
          fill_barcode_typ_list
          fill_barcode_fields(obj)
          data_shown
        end

        # Attribute, die nur Bilder haben
        if obj[GOA_TYP] == PICTUREOBJECT
          data_shown
          @lf.spinner_image_page.enable
        else
          @lf.spinner_image_page.disable
        end

        if obj[GOA_TYP] == BOXOBJECT
          @lf.tabitem_box.shown = true
          @lf.tabitem_box.recalc
          @lf.textfield_box_fill_color.text = obj[GOA_FILL_COLOR]
          @lf.textfield_box_border_color.text = obj[GOA_BORDER_COLOR]
          @lf.textfield_box_border_width.text = obj[GOA_BORDER_WIDTH]
          @lf.textfield_box_corner_radius.text = obj[GOA_CORNER_RADIUS]
          no_data_shown
        end

        if obj[GOA_TYP] == EMBEDOBJECT
          data_shown
        end
      end

      draw_preview(true)
    end
    #---------------------------------------------------------------------------------------------------------

    def sel_list_box_changed(sender)
      # ~ obj[GOA_FONT_HEIGHT] = (fontdesc.size.to_f/10).to_s

      if sender.wdg_name == "listbox_fonts"
        font = @lf.listbox_fonts.getItemData(@lf.listbox_fonts.currentItem)
        @lf.textfield_font_file.enabled = font == "from_file"
        obj_attr_changed(GOA_FONT_TYP, font)
      elsif sender.wdg_name == "listbox_barcode_typ"
        bc = @lf.listbox_barcode_typ.getItemText(@lf.listbox_barcode_typ.currentItem)
        obj_attr_changed(GOA_BARCODE_TYP, bc)
      else
        raise "unknown sender. Programmers fault. :-("
      end
    end
    #---------------------------------------------------------------------------------------------------------

    # füllt die Barcode-Typ-Auswahlliste mit den möglichen Barcodes
    def fill_barcode_typ_list
      @lf.listbox_barcode_typ.clearItems
      @barcodes.each do |bc|
        @lf.listbox_barcode_typ.appendItem(bc.to_s)
      end
    end
    #---------------------------------------------------------------------------------------------------------

    # füllt die Barcode-spezifischen Felder mit den gewählten Optionen aus dem Layout
    def fill_barcode_fields(obj)
      # den gewählten Parameter in den entsprechenden Listen markieren
      bc_typ = obj[GOA_BARCODE_TYP]
      bc_id = @barcodes.index(bc_typ.to_sym)
      FXSelectionDialog.new(@parent.app, I18n.t(:barcode_is_not_avaliable, default: "Der Barcode-Typ %{bc_typ} existiert nicht in der Liste der verfügbaren Barcodes. Der Wert wird auf 'NONE' gesetzt.", bc_typ: ), [I18n.t(:ok_button, default: "&OK")]) unless bc_id
      @lf.listbox_barcode_typ.currentItem = bc_id if bc_id
    end

    # füllt die Font-Auswahlliste mit den möglichen Fonts
    def fill_font_list
      # Font-Name
      rmfl = Printer::SvgDrawer.builtin_font_names.keys
      rmfl.sort!
      @lf.listbox_fonts.clearItems
      @lf.listbox_fonts.appendItem(I18n.t(:font_selection_please_select_entry, default: "Bitte auswählen"))
      idx = @lf.listbox_fonts.appendItem(I18n.t(:font_selection_from_file, default: "aus Font-Datei")) # humanreadable
      @lf.listbox_fonts.setItemData(idx, "from_file")      # font name or file

      rmfl.each do |rmf|
        idx = @lf.listbox_fonts.appendItem(rmf) # humanreadable
        @lf.listbox_fonts.setItemData(idx, rmf)         # font name or file
      end
    end

    # füllt die Font-spezifischen Felder mit den gewählten Optionen aus dem Layout
    def fill_font_fields(obj)
      # die Schriftgröße zurücklesen
      @lf.textfield_fontsize.text = obj[GOA_FONT_HEIGHT]
      @lf.textfield_line_spacing.text = obj[GOA_LINE_SPACING]

      font_typ = obj[GOA_FONT_TYP]
      # den gewählten Parameter in den entsprechenden Listen markieren
      set_listbox_value(:listbox_fonts, font_typ)
      @lf.textfield_font_file.enabled = font_typ == "from_file"
      @lf.textfield_font_file.text = obj[GOA_FONT_FILE]
    end

    # selectiert in der über listbox_name angegebenen Listbox den Eintrag, der Value entspricht
    # wird beim Laden benötigt, um aus den Layoutdaten die Einstellungen zu restaurieren
    def set_listbox_value(listbox_name, value)
      ft_idx = nil
      idx = 0
      @lf.send(listbox_name).each do |t, i, d|
        if d == value
          ft_idx = idx
          break
        end
        idx += 1
      end
      if ft_idx
        @lf.send(listbox_name).currentItem = ft_idx
      end
    end

    # aktiviert ein einzeiliges Textfeld für die Eingabe der Daten (wird für Barcode und Bilder gebraucht)
    def data_shown
      @lf.textfield_data.shown = false
      @lf.label_textblock.shown = false
      @lf.textfield_data_non_text.shown = true
      @lf.label_textfield.shown = true
      @lf.menubutton_enhanced_data_edit.shown = true
      @lf.menubutton_enhanced_data_text_edit.shown = false
    end

    # deaktiviert die Textfelder für Dateneingabe
    def no_data_shown
      @lf.textfield_data.shown = false
      @lf.label_textblock.shown = false
      @lf.textfield_data_non_text.shown = false
      @lf.label_textfield.shown = false
      @lf.menubutton_enhanced_data_edit.shown = false
      @lf.menubutton_enhanced_data_text_edit.shown = false
    end

    # aktiviert ein mehrzeiliges Textfeld für die Eingabe der Daten (wird für Text gebraucht)
    def data_block_shown
      @lf.textfield_data.shown = true
      @lf.label_textblock.shown = true
      @lf.textfield_data_non_text.shown = false
      @lf.label_textfield.shown = false
      @lf.menubutton_enhanced_data_edit.shown = false
      @lf.menubutton_enhanced_data_text_edit.shown = true
    end

    def clipboard_action(action)
      label = if action == :cut
        I18n.t(:undo_cut_objects, default: "Ausschneiden")
      else
        I18n.t(:undo_paste_objects, default: "Einfügen")
      end
      @layout.commit_change(label) { execute_clipboard_action(action) }
    end

    private def execute_clipboard_action(action)
      if [:cut, :copy].include?(action)
        if @parent.acquireClipboard([@drag_type])
          @clipboard_xml_frag, changed = @layout_file.send("clipboard_#{action}", @selected_object_ids - [JobSetupObjID])
          @selected_object_ids = [] if action == :cut
        end

      elsif [:paste].include?(action)
        data = @parent.getDNDData(FROM_CLIPBOARD, @drag_type)
        after_id = @selected_object_ids.last
        new_ids = @layout_file.clipboard_paste(data, after_id: after_id)
      end
      if changed || new_ids&.any?
        changed_attributes
        fill_objectlist

        self.selected_object_ids = new_ids if new_ids
      end
    end

    # fügt ein GraphicObjekt zur Objektliste hinzu und zeichnet die Vorschau und die Objektliste neu
    # ==== Parameter
    # +typ+:: der Typ des Objekts (Bild, Text, Barcode)
    def manage_objects(action, typ = nil)
      label = case action
      when ADD then I18n.t(:undo_add_object, default: "%{typ} hinzufügen", typ:)
      when COPY then I18n.t(:undo_copy_objects, default: "Objekte kopieren")
      when DELETE then I18n.t(:undo_delete_objects, default: "Objekte löschen")
      end
      @layout.commit_change(label) { execute_manage_objects(action, typ) }
    end

    private def execute_manage_objects(action, typ)
      if action == ADD
        @layout_file.add_object(typ)
        changed_attributes
        num_objs = 1
      elsif action == DELETE
        names = @selected_object_ids.map do |id|
          obj = @layout_file.find_graphic_object_by_id(id)
          "'#{obj[GOA_NAME]}'"
        end
        nn = names.join(", ")
        s = I18n.t(:delete_object_confirmation, default: "Wollen Sie wirklich %{count} %{nameslist} löschen?", count: names.size, nameslist: nn)
        error_WahlMessage = FXSelectionDialog.new(@parent.app, s, [I18n.t(:delete_button, default: "&Löschen"), I18n.t(:cancel_button, default: "&Abbrechen")])
        error_WahlMessage.execute
        if error_WahlMessage.selection == 0
          @layout_file.delete_objects(@selected_object_ids)
          changed_attributes
        end
      elsif action == COPY
        @layout_file.copy_objects(@selected_object_ids)
        changed_attributes
        num_objs = @selected_object_ids.size
      end

      @selected_object_ids = []
      fill_objectlist

      if action == ADD || action == COPY
        # neu hinzugefügtes Objekt aktiv schalten
        notify = true
        @lf.iconlist_objects.setCurrentItem(@lf.iconlist_objects.numItems - 1, notify)
        (@lf.iconlist_objects.numItems - num_objs..@lf.iconlist_objects.numItems - 1).each do |pos|
          @lf.iconlist_objects.selectItem(pos, notify)
        end
      end

      draw_preview(true)
    end

    OBJTYP_TO_IMAGE = {
      TEXTOBJECT => "insert-text",
      TEXTSTYLE => "font-x-generic",
      BARCODEOBJECT => "measure",
      PICTUREOBJECT => "insert-image",
      BOXOBJECT => "draw-rectangle",
      EMBEDOBJECT => "libreoffice-oasis-master-document",
    }

    # füllt die Objektliste des Layout-Dialogs mit den Name der graphischen Objekte
    def fill_objectlist
      # Objekt-Liste leeren
      @lf.iconlist_objects.clearItems
      @lf.iconlist_objects.appendItem(["", I18n.t(:objectlist_job_settings, default: "Job-Einstellungen")].join("\t"), nil, nil, JobSetupObjID)

      if @layout_file
        # Array mit sortierten Objekt-ID's holen
        @layout_file.sorted_id_list.each do |id|
          go = @layout_file.find_graphic_object_by_id(id)
          @lf.iconlist_objects.appendItem([go[GOA_NAME], go[GOA_TYP]].join("\t"), nil, loadImage("mcc2/images/#{OBJTYP_TO_IMAGE[go[GOA_TYP]]}.png"), id)
        end
      end
    end

    # diese Methode liest die allgemeinen Einstellungen des Layouts aus dem XML aus und befüllt damit die Bearbeitungsfelder im Tab 'Allgemein'
    def fill_layout_attr_tab
      @lf.textfield_x_offset.text = @layout_file.get_attr_value(S_X_OFFSET)
      @lf.textfield_y_offset.text = @layout_file.get_attr_value(S_Y_OFFSET)
      @lf.textfield_page_width.text = @layout_file.get_attr_value(S_WIDTH)
      @lf.textfield_page_height.text = @layout_file.get_attr_value(S_HEIGHT)
      Layout.set_combobox_by_data(@lf.combobox_datasource_typ, @layout_file.get_attr_value(S_DATASOURCETYP))
      Layout.set_combobox_by_data(@lf.combobox_datasource_encoding, @layout_file.get_attr_value(S_DATASOURCEENCODING))
      set_check_button("checkbutton_contactless", @layout_file.get_attr_value(S_CONTACTLESS), true)
      set_check_button("checkbutton_contact", @layout_file.get_attr_value(S_CONTACT), true)
      set_check_button("checkbutton_magstripe", @layout_file.get_attr_value(S_MAGSTRIPE), true)
      set_check_button("checkbutton_duplex", @layout_file.get_attr_value(S_DUPLEX), true)
      set_check_button("checkbutton_flip_front", @layout_file.get_attr_value(S_FRONT_FLIP), true)
      set_check_button("checkbutton_flop_front", @layout_file.get_attr_value(S_FRONT_FLOP), true)
      set_check_button("checkbutton_flip_back", @layout_file.get_attr_value(S_BACK_FLIP), true)
      set_check_button("checkbutton_flop_back", @layout_file.get_attr_value(S_BACK_FLOP), true)
    end

    def set_check_button(objectname, state, enabled)
      @lf.send(objectname).state = state == S_TRUE
      @lf.send(objectname).enabled = enabled
    end

    def move_selected(x, y, modifier=0)
      step = if modifier & Fox::SHIFTMASK != 0
        0.1
      elsif modifier & Fox::CONTROLMASK != 0
        10
      else
        1
      end
      label = I18n.t(:undo_move_objects, default: "Verschieben")
      @layout.commit_change(label, merge_key: [:move, @selected_object_ids.dup]) do
        @selected_object_ids.each do |id|
          next if id < 0
          go = @layout_file.find_graphic_object_by_id(id)
          go[GOA_X] = go[GOA_X].to_f + x * step
          go[GOA_Y] = go[GOA_Y].to_f + y * step
        end

        changed_attributes if x != 0 || y != 0
      end
      @layout.set_focus(:preview)
    end

    def draw_preview(immediately = false)
      @layout.draw_preview(immediately)
    end

    def changed_attributes
      @layout.changed_attributes
      draw_preview
    end
  end
end
