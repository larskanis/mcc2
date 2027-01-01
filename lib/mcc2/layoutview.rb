module Mcc2
  require "mcc2/layoutview_dlg"

  class Layoutview
    include Fox
    include FxHelpers

    JobSetupObjID = -1
    DRAG_TYPE_NAME = "application/x-mcc2+xml"

    # initializes additional elements in the layout dialog, which are impossible or difficult to create in the Fox GUI builder
    # sets parameters of dialog elements
    # defines the actions to be executed at particular events on particular elements of the dialog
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
             [[["Name", 130],
               ["Type", 100],
               ]])
      columns.each do |name, width|
        @lf.iconlist_objects.appendHeader(name, nil, width * $gui_scale)
      end

      @default_back_color = @lf.textfield_data.backColor
      @default_text_color = @lf.textfield_data.textColor

      @lf.splitter_layoutview.setSplit(0, 250 * $gui_scale)
      @lf.splitter12.setSplit(0, 70 * $gui_scale)

      # .............................................................................................
      # define the actions to be executed when anything is changed in the layout

      # the buttons for changing the object order
      @lf.button_up.connect(SEL_COMMAND) { object_move_up_down(UP) }
      @lf.button_down.connect(SEL_COMMAND) { object_move_up_down(DOWN) }

      @text_field_trigger = SEL_CHANGED
      #      text_field_trigger = SEL_CHANGED # is very slow and causes problems with barcode and picture

      # object list
      @lf.iconlist_objects.connect(SEL_SELECTED) { object_selected }
      @lf.iconlist_objects.connect(SEL_DESELECTED) { object_selected }
      @lf.iconlist_objects.connect(SEL_KEYPRESS) do |sender, sel, event|
        if [KEY_Delete, KEY_KP_Delete].include?(event.code)
          manage_objects(DELETE)
          1
        else
          0 # let the list handle all other keys
        end
      end

      # the general object attributes
      @lf.textfield_name.connect(SEL_COMMAND) { obj_attr_changed(GOA_NAME, @lf.textfield_name.text) }

      # the data attributes
      @lf.textfield_data_non_text.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_DATA) }
      @lf.textfield_data_non_text.connect(SEL_COMMAND) { |sender, sel, event| textfield_exit(sender, GOA_DATA) }
      @lf.textfield_data.connect(SEL_CHANGED) { |sender, sel, event| textfield_exit(sender, GOA_DATA) }
      @lf.textfield_sample_data.connect(SEL_CHANGED) { |sender, sel, event| textfield_exit(sender, GOA_SAMPLE_DATA) }
      @lf.checkbutton_data_from_sample.connect(SEL_COMMAND) do
        enable_fxtext( @lf.textfield_data, !@lf.checkbutton_data_from_sample.checked?)
        enable_fxtext( @lf.textfield_data_non_text, !@lf.checkbutton_data_from_sample.checked?)
        obj_attr_changed(GOA_DATA_FROM_SAMPLE, @lf.checkbutton_data_from_sample.state)
      end

      # the font attributes
      @lf.textfield_text_color.connect(SEL_COMMAND) { |sender, sel, event| textfield_exit(sender, GOA_FONT_COLOR) }
      @lf.button_text_color.connect(SEL_COMMAND) { text_color_dialog(@lf.textfield_text_color) }
      @lf.radiomutex_justify.on_event_selected do |r|
        v = if r==@lf.radiobutton_just_l then S_JUST_LEFT
        elsif r==@lf.radiobutton_just_m then S_JUST_MID
        elsif r==@lf.radiobutton_just_r then S_JUST_RIGHT
        end
        obj_attr_changed(GOA_JUSTIFICATION, v)
      end

      # the position attributes
      @lf.textfield_x.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_X) }
      @lf.textfield_y.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_Y) }
      @lf.textfield_width.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_WIDTH) }
      @lf.textfield_height.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_HEIGHT) }
      @lf.textfield_rotation.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_ROTATION) }

      # the text fields for the general layout options
      @lf.textfield_x_offset.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, S_X_OFFSET) }
      @lf.textfield_y_offset.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, S_Y_OFFSET) }
      @lf.textfield_page_width.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, S_WIDTH) }
      @lf.textfield_page_height.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, S_HEIGHT) }
      l = @lf.combobox_datasource_typ
      l.clearItems
      l.appendItem(I18n.t(:datasource_type_none, default: "no data - static layout"), NONE)
      l.appendItem(I18n.t(:datasource_type_csv, default: "CSV file"), CSV)
      l.appendItem(I18n.t(:datasource_type_dbf, default: "DBF file"), DBF)
      l.appendItem(I18n.t(:datasource_type_database, default: "Database"), DATABASE)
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

      # the selection on which side the object shall be printed
      @lf.spinner_seiten_nr.connect(SEL_COMMAND) { obj_attr_changed(GOA_PAGE_NR, @lf.spinner_seiten_nr.value - 1, merge: true) }
      @lf.spinner_seiten_nr.range = (1..999)
      @lf.spinner_layer.connect(SEL_COMMAND) { obj_attr_changed(GOA_LAYER, @lf.spinner_layer.value, merge: true) }
      @lf.spinner_image_page.connect(SEL_COMMAND) { obj_attr_changed(GOA_IMAGE_PAGE, @lf.spinner_image_page.value, merge: true) }
      @lf.spinner_image_page.range = (1..999)

      # the check button for the simplex/duplex setting
      @lf.checkbutton_duplex.connect(SEL_COMMAND) { |sender, sel, event| change_chkbtn(sender, S_DUPLEX) }
      @lf.checkbutton_flip_front.connect(SEL_COMMAND) { |sender, sel, event| change_chkbtn(sender, S_FRONT_FLIP) }
      @lf.checkbutton_flop_front.connect(SEL_COMMAND) { |sender, sel, event| change_chkbtn(sender, S_FRONT_FLOP) }
      @lf.checkbutton_flip_back.connect(SEL_COMMAND) { |sender, sel, event| change_chkbtn(sender, S_BACK_FLIP) }
      @lf.checkbutton_flop_back.connect(SEL_COMMAND) { |sender, sel, event| change_chkbtn(sender, S_BACK_FLOP) }

      # the button at the object attributes for extended editing of the data (use variables of the data source etc.)
      @lf.menubutton_enhanced_data_edit.connect(SEL_LEFTBUTTONPRESS) { variable_insertion_button_clicked(@lf.menubutton_enhanced_data_edit, @lf.textfield_data_non_text) }
      @lf.menubutton_enhanced_data_text_edit.connect(SEL_LEFTBUTTONPRESS) { variable_insertion_button_clicked(@lf.menubutton_enhanced_data_text_edit, @lf.textfield_data) }
      @lf.menubutton_insert_style_into_data.connect(SEL_LEFTBUTTONPRESS) { data_edit_text_style(@lf.menubutton_insert_style_into_data, @lf.textfield_data) }
      @lf.menubutton_insert_style_into_sample_data.connect(SEL_LEFTBUTTONPRESS) { data_edit_text_style(@lf.menubutton_insert_style_into_sample_data, @lf.textfield_sample_data) }

      @lf.menubutton_sample_data.connect(SEL_LEFTBUTTONPRESS) { button_sample_data }
      @layout.add_tipText_to_filedialog_for_textfield(@lf.textfield_sample_data)

      # the list box for selecting the font
      @lf.listbox_fonts.connect(SEL_COMMAND) { |sender, sel, event| sel_list_box_changed(sender) }
      @lf.textfield_font_file.connect(SEL_COMMAND) { |sender, sel, event| textfield_exit(sender, GOA_FONT_FILE) }
      @layout.connect_filebutton_to_textfield(@lf.button_fontfile_select, @lf.textfield_font_file,
        filepatterns: ["Truetype/Opentype font (*.ttf,*.otf)", "PS-type1 font (*.pfb)", "All Files (*)"])
      @lf.textfield_fontsize.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_FONT_HEIGHT) }
      @lf.textfield_line_spacing.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_LINE_SPACING) }

      # the check buttons for setting whether magnetic stripe, contact chip and contactless chip shall be personalized
      @lf.checkbutton_contactless.connect(SEL_COMMAND) { |sender, sel, event| change_chkbtn(sender, S_CONTACTLESS) }
      @lf.checkbutton_contact.connect(SEL_COMMAND) { |sender, sel, event| change_chkbtn(sender, S_CONTACT) }
      @lf.checkbutton_magstripe.connect(SEL_COMMAND) { |sender, sel, event| change_chkbtn(sender, S_MAGSTRIPE) }

      @lf.textfield_box_fill_color.connect(SEL_COMMAND) { |sender, sel, event| textfield_exit(sender, GOA_FILL_COLOR) }
      @lf.button_box_fill_color.connect(SEL_COMMAND) { text_color_dialog(@lf.textfield_box_fill_color) }
      @lf.textfield_box_border_color.connect(SEL_COMMAND) { |sender, sel, event| textfield_exit(sender, GOA_BORDER_COLOR) }
      @lf.button_box_border_color.connect(SEL_COMMAND) { text_color_dialog(@lf.textfield_box_border_color) }
      @lf.textfield_box_border_width.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_BORDER_WIDTH) }
      @lf.textfield_box_corner_radius.connect(@text_field_trigger) { |sender, sel, event| textfield_exit(sender, GOA_CORNER_RADIUS) }

      # the check buttons for deleting and copying graphic objects
      @lf.button_copy.enabled = false
      @lf.button_copy.connect(SEL_COMMAND) { manage_objects(COPY) }
      @lf.button_delete.enabled = false
      @lf.button_delete.connect(SEL_COMMAND) { manage_objects(DELETE) }
      @lf.button_move_up.connect(SEL_COMMAND) {|sender, sel, event| move_selected(0, -1) }
      @lf.button_move_down.connect(SEL_COMMAND) {|sender, sel, event| move_selected(0, 1) }
      @lf.button_move_left.connect(SEL_COMMAND) {|sender, sel, event| move_selected(-1, 0) }
      @lf.button_move_right.connect(SEL_COMMAND) {|sender, sel, event| move_selected(1, 0) }

      # the text fields for the magnetic stripe attributes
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

    # creates text fields for entering the chip parameters
    # creates as many fields as defined in the method anz_params of class Chip
    # creates an array in which all fields are stored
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
      # fills the list with the overview of the graphic objects
      fill_objectlist

      # the general layout attributes
      fill_layout_attr_tab

      # the chip attributes
      chip = @layout_file.chip_object
      chip.params.each_with_index do |param, idx|
        @chipparam_textfields[idx].text = param
      end

      # the magnetic stripe attributes
      mag_attrs = @layout_file.magstripe_object
      @lf.textfield_spur1.text = mag_attrs[S_MSSPUR1]
      @lf.textfield_spur2.text = mag_attrs[S_MSSPUR2]
      @lf.textfield_spur3.text = mag_attrs[S_MSSPUR3]
    end

    def data_edit_text_style(menubutton, textfield)
      menupane = menubutton.menu
      menupane.each_child(&:delete)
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

    # the reaction when the state of a check button was changed
    # sets the changed flag
    # ==== Parameter
    # +sender+::    the object that sent the event
    # +attr_name+:: the name of the attribute
    def change_chkbtn(sender, attr_name)
      attr_changed(attr_name, sender.state.to_s)
    end
    #---------------------------------------------------------------------------------------------------------

    # this method moves an object up or down in the list of objects
    # The position affects the print image. If a picture is printed for example, objects
    # which are further up in the list, are printed behind this picture.
    # ==== Parameter
    # +dest+:: the direction (UP or DOWN)
    def object_move_up_down(dest)
      @layout.commit_change(I18n.t(:undo_reorder_objects, default: "Change order")) do
        reorder_selected_objects(dest)
      end
    end

    private def reorder_selected_objects(dest)
      # first get a sorted list of all IDs of the graphic objects
      obj_arr = @layout_file.sorted_id_list

      # determine the positions in this list and process them from top to bottom
      positions = @selected_object_ids.map do |object_id|
        obj_arr.index(object_id)
      end.sort
      # or from bottom to top, if objects are moved down
      positions.reverse! if dest == DOWN

      positions.each do |pos|
        # then swap the corresponding object with the nearest one
        if dest == UP
          obj_arr[pos], obj_arr[pos - 1] = obj_arr[pos - 1], obj_arr[pos]
        elsif dest == DOWN
          obj_arr[pos], obj_arr[pos + 1] = obj_arr[pos + 1], obj_arr[pos]
        end
      end

      # Now reindex in the XML
      @layout_file.reorder_id_list(obj_arr)

      # set changed flag
      changed_attributes

      # update object list
      currentItem = @lf.iconlist_objects.currentItem
      selected_items = @lf.iconlist_objects.map.with_index.select { |i, x| i.selected? }.map(&:last)
      fill_objectlist
      @selected_object_ids = []

      # set cursor in the list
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

    # opens a dialog for selecting the text color and
    # enters it into the text field for the color
    # redraws the preview afterwards
    def text_color_dialog(textfield)
      cdlg = FXColorDialog.new(@parent, I18n.t(:text_color_dialog_caption, default: "Text color"))
      if cdlg.execute > 0 && textfield.text != cdlg.rgba
        s = cdlg.rgba.to_i.to_s(16)
        textfield.setText([s[6, 2], s[4, 2], s[2, 2], s[0, 2]].join, true)
      end
    end

    def attr_changed(attr, value, base: S_LAYOUT, merge: false)
      label = I18n.t(:undo_layout_property, default: "Change layout setting")
      @layout.commit_change(label, merge_key: merge ? [base, attr] : nil) do
        changed_attributes if @layout_file.set_attr_value(attr, value, base)
      end
    end

    def obj_attr_changed(attr, value, merge: false)
      label = I18n.t(:undo_object_property, default: "Change object property")
      @layout.commit_change(label, merge_key: merge ? [@selected_object_ids.dup, attr] : nil) do
        if @layout_file.set_object_by_ids(@selected_object_ids, attr, value.to_s)
          changed_attributes
          fill_objectlist if [GOA_NAME, GOA_TYP].include?(attr)
        end
      end
    end
    #---------------------------------------------------------------------------------------------------------

    # writes the text of particular text fields to the respective attribute in the XML structure
    # sets the changed flag
    # ==== Parameter
    # +sender+::    the object that sent the event
    # +attr_name+:: the name of the attribute
    def textfield_exit(sender, attr_name)
      @edited_textfield = sender
      if attr_name == S_CHIPPARAMS
        # determine the ID from the name of the text field (they are numbered consecutively)
        id = sender.wdg_name.split("_")[-1].to_i

        # find the corresponding parameter
        attr_changed("#{S_PARAM}_#{id + 1}", sender.text, base: S_CHIP, merge: true)
      elsif [S_X_OFFSET, S_Y_OFFSET, S_WIDTH, S_HEIGHT].include?(attr_name)
        attr_changed(attr_name, sender.text, merge: true)
      elsif [S_MSSPUR1, S_MSSPUR2, S_MSSPUR3].include?(attr_name)
        attr_changed(attr_name, sender.text, base: S_MAGSTRIPEPARAMS, merge: true)
      else
        # all graphic objects are processed in this branch
        obj_attr_changed(attr_name, sender.text, merge: true)
      end
    end

    # disable the display of the object attributes, if no object is selected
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

    # disables the buttons for moving the objects in the object list (for example if no object is selected)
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

    # when another object is selected in the object list, this method updates the displayed values,
    # e.g. enables only the tabs matching the object type, etc.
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

        # first disable all object tabs to ensure that only those specific to the object type are shown
        activate_object_tabs(false)
        activate_job_tabs(false)
        activate_copy_delete

        # enable the buttons for changing the order
        positions = @selected_object_ids.map { |id| @lf.iconlist_objects.findItemByData(id) }
        @lf.button_up.enabled = positions.all? { |po| po > 1 }
        num_objects = @layout_file.sorted_id_list.length
        @lf.button_down.enabled = positions.all? { |po| po < num_objects }

        obj = @layout_file.find_graphic_object_by_id(@selected_object_ids.last)

        @lf.tabitem_object.shown = true
        # data attributes
        @lf.textfield_name.text = obj[GOA_NAME]

        # read general attributes
        if [BARCODEOBJECT, TEXTOBJECT, PICTUREOBJECT, EMBEDOBJECT, BOXOBJECT].include?(obj[GOA_TYP])
          @lf.tabitem_posit.shown = true

          # position attributes
          @lf.textfield_x.text = obj[GOA_X]
          @lf.textfield_y.text = obj[GOA_Y]
          @lf.textfield_width.text = obj[GOA_WIDTH]
          @lf.textfield_height.text = obj[GOA_HEIGHT]
          @lf.textfield_rotation.text = obj[GOA_ROTATION]
          @lf.textfield_rotation.text = obj[GOA_ROTATION]
          @lf.spinner_seiten_nr.value = obj[GOA_PAGE_NR].to_i + 1
          @lf.spinner_layer.value = obj[GOA_LAYER].to_i
        end

        # read type specific attributes
        if [BARCODEOBJECT, TEXTOBJECT, PICTUREOBJECT, EMBEDOBJECT].include?(obj[GOA_TYP])
          @lf.textfield_sample_data.text = obj[GOA_SAMPLE_DATA]
          @lf.textfield_data.text = obj[GOA_DATA]
          @lf.textfield_data_non_text.text = obj[GOA_DATA]
          @lf.checkbutton_data_from_sample.state = obj[GOA_DATA_FROM_SAMPLE] == S_TRUE
          enable_fxtext( @lf.textfield_data, !@lf.checkbutton_data_from_sample.checked?)
          enable_fxtext( @lf.textfield_data_non_text, !@lf.checkbutton_data_from_sample.checked?)
        end

        # attributes of barcodes and texts
        if [TEXTOBJECT, BARCODEOBJECT, TEXTSTYLE].include?(obj[GOA_TYP])
          @lf.tabitem_font.shown = true
          @lf.textfield_text_color.text = obj[GOA_FONT_COLOR]

          # set the radio button of the alignment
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

        # attributes of texts only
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

        # attributes of barcodes only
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

        # attributes of pictures only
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

    # fills the barcode type selection list with the available barcodes
    def fill_barcode_typ_list
      @lf.listbox_barcode_typ.clearItems
      @barcodes.each do |bc|
        @lf.listbox_barcode_typ.appendItem(bc.to_s)
      end
    end
    #---------------------------------------------------------------------------------------------------------

    # fills the barcode specific fields with the selected options from the layout
    def fill_barcode_fields(obj)
      # mark the selected parameter in the corresponding lists
      bc_typ = obj[GOA_BARCODE_TYP]
      bc_id = @barcodes.index(bc_typ.to_sym)
      FXSelectionDialog.new(@parent.app, I18n.t(:barcode_is_not_avaliable, default: "The barcode type %{bc_typ} does not exist in the list of available barcodes. The value is set to 'NONE'.", bc_typ: ), [I18n.t(:ok_button, default: "&OK")]) unless bc_id
      @lf.listbox_barcode_typ.currentItem = bc_id if bc_id
    end

    # fills the font selection list with the available fonts
    def fill_font_list
      # font name
      rmfl = Fonts.installed.keys
      rmfl.sort!
      @lf.listbox_fonts.clearItems
      @lf.listbox_fonts.appendItem(I18n.t(:font_selection_please_select_entry, default: "Please select"))
      idx = @lf.listbox_fonts.appendItem(I18n.t(:font_selection_from_file, default: "from font file")) # humanreadable
      @lf.listbox_fonts.setItemData(idx, "from_file")      # font name or file

      rmfl.each do |rmf|
        idx = @lf.listbox_fonts.appendItem(rmf) # humanreadable
        @lf.listbox_fonts.setItemData(idx, rmf)         # font name or file
      end
    end

    # fills the font specific fields with the selected options from the layout
    def fill_font_fields(obj)
      # read back the font size
      @lf.textfield_fontsize.text = obj[GOA_FONT_HEIGHT]
      @lf.textfield_line_spacing.text = obj[GOA_LINE_SPACING]

      font_typ = obj[GOA_FONT_TYP]
      # mark the selected parameter in the corresponding lists
      set_listbox_value(:listbox_fonts, font_typ)
      @lf.textfield_font_file.enabled = font_typ == "from_file"
      @lf.textfield_font_file.text = obj[GOA_FONT_FILE]
    end

    # selects the entry matching value in the list box given by listbox_name
    # is required at loading to restore the settings from the layout data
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

    # enables a single-line text field for entering the data (used for barcode and pictures)
    def data_shown
      @lf.textfield_data.shown = false
      @lf.label_textblock.shown = false
      @lf.textfield_data_non_text.shown = true
      @lf.label_textfield.shown = true
      @lf.menubutton_enhanced_data_edit.shown = true
      @lf.menubutton_enhanced_data_text_edit.shown = false
    end

    # disables the text fields for data input
    def no_data_shown
      @lf.textfield_data.shown = false
      @lf.label_textblock.shown = false
      @lf.textfield_data_non_text.shown = false
      @lf.label_textfield.shown = false
      @lf.menubutton_enhanced_data_edit.shown = false
      @lf.menubutton_enhanced_data_text_edit.shown = false
    end

    # enables a multi-line text field for entering the data (used for text)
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
        I18n.t(:undo_cut_objects, default: "Cut")
      else
        I18n.t(:undo_paste_objects, default: "Paste")
      end
      @layout.commit_change(label) { execute_clipboard_action(action) }
    end

    private def execute_clipboard_action(action)
      if [:cut, :copy].include?(action)
        if @parent.acquireClipboard([@drag_type])
          @clipboard_xml_frag, changed = @layout_file.send("clipboard_#{action}", @selected_object_ids - [JobSetupObjID])
        end

      elsif [:paste].include?(action)
        data = @parent.getDNDData(FROM_CLIPBOARD, @drag_type)
        after_id = @selected_object_ids.last
        new_ids = @layout_file.clipboard_paste(data, after_id: after_id)
      end
      if changed || new_ids&.any?
        changed_attributes
        fill_objectlist

        # The object ids have changed, so that the preview must get the new selection, too
        @layout.selected_object_ids = new_ids || []
      end
    end

    # adds a graphic object to the object list and redraws the preview and the object list
    # ==== Parameter
    # +typ+:: the type of the object (picture, text, barcode)
    def manage_objects(action, typ = nil)
      label = case action
      when ADD then I18n.t(:undo_add_object, default: "Add %{typ}", typ:)
      when COPY then I18n.t(:undo_copy_objects, default: "Copy objects")
      when DELETE then I18n.t(:undo_delete_objects, default: "Delete objects")
      end
      @layout.commit_change(label) { execute_manage_objects(action, typ) }
    end

    private def execute_manage_objects(action, typ)
      if action == ADD
        @layout_file.add_object(typ)
        changed_attributes
        num_objs = 1
      elsif action == DELETE
        ids = @selected_object_ids - [JobSetupObjID]
        return if ids.empty?

        @layout_file.delete_objects(ids)
        changed_attributes
      elsif action == COPY
        @layout_file.copy_objects(@selected_object_ids)
        changed_attributes
        num_objs = @selected_object_ids.size
      end

      @selected_object_ids = []
      fill_objectlist

      if action == ADD || action == COPY
        # activate the newly added object
        notify = true
        @lf.iconlist_objects.setCurrentItem(@lf.iconlist_objects.numItems - 1, notify)
        (@lf.iconlist_objects.numItems - num_objs..@lf.iconlist_objects.numItems - 1).each do |pos|
          @lf.iconlist_objects.selectItem(pos, notify)
        end
      elsif action == DELETE
        # The ids of the remaining objects have changed, so that the preview must forget the old selection
        @layout.selected_object_ids = []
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

    # fills the object list of the layout dialog with the names of the graphic objects
    def fill_objectlist
      # clear object list
      @lf.iconlist_objects.clearItems
      @lf.iconlist_objects.appendItem(["", I18n.t(:objectlist_job_settings, default: "Job Settings")].join("\t"), nil, nil, JobSetupObjID)

      if @layout_file
        # get array of sorted object IDs
        @layout_file.sorted_id_list.each do |id|
          go = @layout_file.find_graphic_object_by_id(id)
          @lf.iconlist_objects.appendItem([go[GOA_NAME], go[GOA_TYP]].join("\t"), nil, loadImage("mcc2/images/#{OBJTYP_TO_IMAGE[go[GOA_TYP]]}.png"), id)
        end
      end
    end

    # this method reads the general settings of the layout from the XML and fills the edit fields in the tab 'General' with them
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
      label = I18n.t(:undo_move_objects, default: "Move")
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
