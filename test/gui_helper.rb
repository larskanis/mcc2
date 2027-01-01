require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "mcc2"
require "mcc2/mcc2gui"

# Drives the real widgets, but without showing the main window. Needs a running X server on Linux.
module GuiHelper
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
    GuiHelper.gui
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
    GuiHelper.gui.open_layout(@file)
    @layout = GuiHelper.gui.instance_variable_get(:@mdiclient).activeChild.userData
    @view = @layout.instance_variable_get(:@layoutview)
    @lf = @view.instance_variable_get(:@lf)
    @list = @layout.instance_variable_get(:@undo_list)
  end
end
