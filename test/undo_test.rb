require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "mcc2"
require "mcc2/mcc2gui"

# Drives the real widgets, but without showing the main window. Needs a running X server on Linux.
class UndoTest < Minitest::Test
  include Fox
  include Mcc2

  def self.gui
    @gui ||= begin
      Locales.init
      I18n.locale = "en"
      app = FX::App.new("MCC2-test", "larskanis")
      $gui_scale = 1.0
      # A modal dialog would block the test
      [:error, :question, :warning].each do |m|
        FXMessageBox.define_singleton_method(m) { |*args| raise "unexpected message box: #{args[2..].inspect}" }
      end
      gui = Mcc2Gui.new(app, $gui_scale)
      app.create
      gui
    end
  end

  def setup
    self.class.gui
    @dir = Dir.mktmpdir
    @file = File.join(@dir, "test.mcc2")
    FileUtils.cp(File.expand_path("layouts/color_test.xml", __dir__), @file)
    # Convert to the current file version, so that it's loaded unchanged
    # and use a printer without driver, because a missing driver opens an error dialog
    lf = LayoutFile.load_from_xml(@file)
    lf.set_attr_value(S_PRINTERTYPE, "FilePrinter")
    lf.save
    open_layout
  end

  def teardown
    @layout&.close
    FileUtils.rm_rf(@dir)
  end

  def open_layout
    self.class.gui.open_layout(@file)
    @layout = self.class.gui.instance_variable_get(:@mdiclient).activeChild.userData
    @view = @layout.instance_variable_get(:@layoutview)
    @lf = @view.instance_variable_get(:@lf)
    @list = @layout.instance_variable_get(:@undo_list)
  end

  def xml
    @layout.layout_file.snapshot.to_xml(indent: 2)
  end

  def select(*ids)
    @layout.selected_object_ids = ids
  end

  # Execute the block, which must result in one undo step, and verify undo and redo
  def assert_undoable
    before = xml
    count = @list.undoCount
    yield
    after = xml
    refute_equal before, after
    assert_equal count + 1, @list.undoCount
    @layout.undo
    assert_equal before, xml
    @layout.redo
    assert_equal after, xml
    @layout.undo
    assert_equal before, xml
  end

  def test_nothing_to_undo_after_load
    refute @layout.layout_file.changed?
    assert_nil @layout.undo_name
    assert_nil @layout.redo_name
    @layout.undo
    @layout.redo
    refute @layout.layout_file.changed?
  end

  def test_add_all_object_types
    [TEXTOBJECT, TEXTSTYLE, BARCODEOBJECT, PICTUREOBJECT, BOXOBJECT, EMBEDOBJECT].each do |typ|
      assert_undoable { @layout.add_object(typ) }
    end
  end

  def test_copy_and_reorder
    select(0, 1)
    assert_undoable { @view.manage_objects(COPY) }
    select(1)
    assert_undoable { @view.object_move_up_down(UP) }
    select(1)
    assert_undoable { @view.object_move_up_down(DOWN) }
  end

  def test_delete_restores_objects_and_selection
    select(1, 2)
    assert_undoable do
      @view.manage_objects(DELETE)
      assert_empty @view.selected_object_ids
      assert_empty preview_selection
      refute @lf.button_delete.enabled?
    end
    assert_equal [1, 2], @view.selected_object_ids
    assert_equal @layout.layout_file.sorted_id_list.size + 1, @lf.iconlist_objects.numItems
  end

  def preview_selection
    @layout.instance_variable_get(:@preview).instance_variable_get(:@selected_object_ids)
  end

  def test_cut_and_paste_update_selection_of_preview
    select(1, 2)
    assert_undoable do
      @view.clipboard_action(:cut)
      assert_empty @view.selected_object_ids
      assert_empty preview_selection
      refute @lf.button_delete.enabled?
    end
    assert_equal [1, 2], preview_selection

    @layout.redo
    select(0)
    assert_undoable do
      @view.clipboard_action(:paste)
      assert_equal [1, 2], @view.selected_object_ids
      assert_equal [1, 2], preview_selection
    end
  end

  def test_cut_of_job_settings_does_nothing
    select(Layoutview::JobSetupObjID)
    @view.clipboard_action(:cut)
    assert_equal [Layoutview::JobSetupObjID], @view.selected_object_ids
    assert_equal 0, @list.undoCount
  end

  def test_delete_without_graphic_object_does_nothing
    before = xml
    [[], [Layoutview::JobSetupObjID]].each do |ids|
      select(*ids)
      @layout.delete_selected_objects
      assert_equal ids, @view.selected_object_ids
    end
    assert_equal before, xml
    assert_equal 0, @list.undoCount
  end

  def test_job_settings_are_kept_on_delete
    select(Layoutview::JobSetupObjID, 0)
    count = @layout.layout_file.sorted_id_list.size
    assert_undoable do
      @layout.delete_selected_objects
      assert_equal count - 1, @layout.layout_file.sorted_id_list.size
    end
  end

  def test_object_property_and_widgets
    select(0)
    old = @lf.textfield_x.text
    assert_undoable { @lf.textfield_x.text = "42"; @view.textfield_exit(@lf.textfield_x, GOA_X) }
    assert_equal old, @lf.textfield_x.text
    @layout.redo
    assert_equal "42", @lf.textfield_x.text
    assert_equal [0], @view.selected_object_ids
  end

  def test_layout_chip_and_magstripe_property
    { @lf.textfield_page_width => S_WIDTH, @lf.textfield_spur2 => S_MSSPUR2,
      @view.instance_variable_get(:@chipparam_textfields)[4] => S_CHIPPARAMS }.each do |tf, attr|
      old = tf.text
      assert_undoable { tf.text = "77"; @view.textfield_exit(tf, attr) }
      assert_equal old, tf.text
    end
    assert_undoable { @view.attr_changed(S_DUPLEX, "true") }
    refute @lf.checkbutton_duplex.checked?
  end

  def test_printer_and_data_property
    printerview = @layout.instance_variable_get(:@printerview)
    old = printerview.textfield_cab_host.text
    assert_undoable { printerview.attr_changed(S_CABPRINTER_HOST, "example") }
    assert_equal old, printerview.textfield_cab_host.text
    old = printerview.combobox_printertype.text
    assert_undoable { printerview.attr_changed(S_PRINTERTYPE, "PrinterCab") }
    assert_equal old, printerview.combobox_printertype.text

    dataview = @layout.instance_variable_get(:@dataview)
    old = dataview.textfield_datasource.text
    assert_undoable { dataview.textfield_datasource.setText(File.expand_path("test.csv", __dir__), true) }
    assert_equal old, dataview.textfield_datasource.text
  end

  def test_typing_is_merged
    select(0)
    before = xml
    %w[1 12 123].each { |t| @lf.textfield_x.text = t; @view.textfield_exit(@lf.textfield_x, GOA_X) }
    assert_equal 1, @list.undoCount
    @lf.textfield_y.text = "5"
    @view.textfield_exit(@lf.textfield_y, GOA_Y)
    assert_equal 2, @list.undoCount
    @layout.undo
    assert_equal "123", @lf.textfield_x.text
    @layout.undo
    assert_equal before, xml
  end

  def test_moving_is_merged_per_selection
    select(0)
    3.times { @view.move_selected(1, 0) }
    assert_equal 1, @list.undoCount
    select(1)
    @view.move_selected(1, 0)
    assert_equal 2, @list.undoCount
  end

  def test_unchanged_value_is_not_recorded
    select(0)
    @view.obj_attr_changed(GOA_X, @lf.textfield_x.text)
    @view.clipboard_action(:copy)
    assert_equal 0, @list.undoCount
  end

  def test_new_change_drops_redo
    @layout.add_object(TEXTOBJECT)
    @layout.undo
    assert @layout.redo_name
    @layout.add_object(BOXOBJECT)
    assert_nil @layout.redo_name
  end

  def test_changed_flag_follows_saved_state
    @layout.add_object(TEXTOBJECT)
    assert @layout.layout_file.changed?
    @layout.undo
    refute @layout.layout_file.changed?
    @layout.redo
    @layout.store_to_xml
    refute @layout.layout_file.changed?
    @layout.undo
    assert @layout.layout_file.changed?
    @layout.redo
    refute @layout.layout_file.changed?
    assert_equal File.read(@file).lines.size, xml.lines.size
  end

  def test_number_of_steps_is_limited
    (Layout::MAX_UNDO_STEPS + 5).times { |i| @view.attr_changed(S_X_OFFSET, i + 1000) }
    assert_equal Layout::MAX_UNDO_STEPS, @list.undoCount
  end
end
