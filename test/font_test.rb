require "gui_helper"

class FontTest < Minitest::Test
  include GuiHelper

  def test_new_objects_use_available_font
    [TEXTOBJECT, TEXTSTYLE, BARCODEOBJECT].each do |typ|
      @layout.add_object(typ)
      font = @layout.layout_file.sorted_graphic_object_list.to_a.last[GOA_FONT_TYP]
      assert_includes Fonts.installed, font
      # The font must be selected in the font list, too
      assert_equal font, @lf.listbox_fonts.getItemData(@lf.listbox_fonts.currentItem)
    end
  end

  def test_default_name
    assert_equal "Arial", Fonts.default_name(["Abc", "Sans", "Liberation Sans", "Arial"])
    assert_equal "Liberation Sans", Fonts.default_name(["Abc", "Sans", "Liberation Sans", "Arial Bold"])
    assert_equal "Sans", Fonts.default_name(["Abc", "Sans"])
    assert_equal "Abc", Fonts.default_name(["Abc"])
  end

  def test_substitute_name
    linux = ["Liberation Sans", "Liberation Sans Bold", "Sans"]
    assert_equal "Liberation Sans", Fonts.substitute_name("Arial", linux)
    assert_equal "Liberation Sans Bold", Fonts.substitute_name("Arial Bold", linux)
    assert_equal "Arial", Fonts.substitute_name("Liberation Sans", ["Arial"])
    assert_nil Fonts.substitute_name("Arial", ["Arial", "Liberation Sans"])
    assert_nil Fonts.substitute_name("Arial Black", linux)
    assert_nil Fonts.substitute_name("Courier", linux)
    assert_nil Fonts.substitute_name(nil, linux)
  end

  def missing_font
    Fonts::SAME_WIDTH.find { |f| Fonts.substitute_name(f) } || skip("no font to be substituted")
  end

  # Save a layout with a text using the given font
  def save_layout_with_font(font, filename)
    lf = LayoutFile.create_xml(filename)
    lf.add_object(TEXTOBJECT)[GOA_FONT_TYP] = font
    lf.save
    lf
  end

  def test_substituted_font_opens_warning
    font = missing_font
    substitute = Fonts.substitute_name(font)
    @layout.close
    save_layout_with_font(font, @file)

    boxes = []
    FXMessageBox.define_singleton_method(:new) do |_app, _title, text, **|
      boxes << text
      Class.new { def create; end; def show(*); end }.new
    end
    open_layout
    # The message box is opened by a chore
    app = FXApp.instance
    app.addTimeout(300) { app.stop }
    app.run
    assert_equal 1, boxes.size
    assert_includes boxes[0], "'#{font}' -> '#{substitute}': TextObject#0"
    assert_includes boxes[0], "font file"
    assert_equal substitute, @layout.layout_file.sorted_graphic_object_list.first[GOA_FONT_TYP]
    assert @layout.layout_file.changed?
    assert_equal 0, @list.undoCount

    # The warning disappears after saving
    @layout.store_to_xml
    lf = LayoutFile.load_from_xml(@file)
    assert_empty lf.warnings
    refute lf.changed?
    assert_equal substitute, lf.sorted_graphic_object_list.first[GOA_FONT_TYP]
  ensure
    FXMessageBox.singleton_class.send(:remove_method, :new) if boxes
  end

  def test_warning_of_embedded_layout
    inner = File.join(@dir, "inner.mcc2")
    save_layout_with_font(missing_font, inner)
    inner_xml = File.read(inner)
    outer = LayoutFile.create_xml(File.join(@dir, "outer.mcc2"))
    outer.save
    assert_empty LayoutFile.load_from_xml(outer.filename).warnings
    # Embedding the same layout several times gives only one warning
    2.times { outer.add_object(EMBEDOBJECT)[GOA_DATA] = "%D/inner.mcc2" }
    # A layout embedding itself must not recurse endless
    outer.add_object(EMBEDOBJECT)[GOA_DATA] = "%D/outer.mcc2"
    outer.save
    lf = LayoutFile.load_from_xml(outer.filename)
    refute lf.changed?
    warnings = lf.warnings
    assert_equal 1, warnings.size
    assert_match(/\Ainner\.mcc2:\n.*'#{missing_font}' -> .*: TextObject#0$/m, warnings[0])
    assert_equal inner_xml, File.read(inner)

    # Other warnings of embedded layouts are reported as well
    File.write(inner, inner_xml.sub(/version="\d+"/, 'version="3"'))
    warnings = LayoutFile.load_from_xml(outer.filename).warnings
    assert_equal 2, warnings.size
    assert_match(/\Ainner\.mcc2:\n.*MCC2 version < 1\.5\.0/, warnings[0])
  end

  def test_mcc2print_prints_all_warnings
    lf = save_layout_with_font(missing_font, @file)
    lf.set_attr_value(S_BARCODE_DPI, lf.get_attr_value(S_FILEPRINTER_DPI))
    lf.set_attr_value(S_FILEPRINTER_SAVE_AS, File.join(@dir, "out.png"))
    lf.save
    # An older file version gives another warning
    File.write(@file, File.read(@file).sub(/version="\d+"/, 'version="3"'))

    _out, err = capture_io { Mcc2Print.new.start!(@file) }
    assert_includes err, "MCC2 version < 1.5.0"
    assert_includes err, "'#{missing_font}' -> "
    assert File.exist?(File.join(@dir, "out.png"))
  end

  def font_maps
    Fonts.instance_variable_get(:@font_maps)
  end

  def test_pango_font_map_is_not_garbage_collected
    id = Fonts.pango_font_map.object_id
    assert_includes font_maps.keys.map(&:object_id), id
    GC.start
    assert_equal id, Fonts.pango_font_map.object_id
  end

  def test_pango_font_maps_of_finished_threads_are_released
    5.times do
      id = Thread.new { Fonts.pango_font_map.object_id }.value
      refute_equal Fonts.pango_font_map.object_id, id
    end
    # The font map is released after the native thread has ended, which can be a bit later
    sleep 0.1
    Thread.new { Fonts.pango_font_map }.join
    assert_operator font_maps.size, :<=, 3
  end
end
