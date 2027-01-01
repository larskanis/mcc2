require "minitest/autorun"
require "tmpdir"
require "mcc2"
require "mcc2/mcc2gui"

# Closing a layout must not crash, although its preview is still being rendered.
class CloseTest < Minitest::Test
  include Fox

  def test_close_while_rendering
    Mcc2::Locales.init
    I18n.locale = "en"
    $gui_scale = 1.0
    app = FX::App.new("MCC2-test", "larskanis")
    gui = Mcc2::Mcc2Gui.new(app, $gui_scale)
    app.create
    mdi = gui.instance_variable_get(:@mdiclient)
    threads = Thread.list.size

    Dir.mktmpdir do |dir|
      file = File.join(dir, "test.mcc2")
      lf = Mcc2::LayoutFile.create_xml(file)
      lf.add_object(Mcc2::BOXOBJECT)
      lf.save

      rounds = 0
      # Different delays, to close before, while and after rendering
      delays = [0, 1, 3, 5, 10, 20, 40, 80, 150] * 3
      step = proc do
        gui.open_layout(file)
        app.addTimeout(delays[rounds]) do
          rounds += 1
          if rounds.odd?
            gui.close_layout
          else
            # like the close button of the window
            mdi.activeChild.handle(nil, Fox.FXSEL(SEL_COMMAND, FXMDIChild::ID_MDI_CLOSE), nil)
          end
          GC.start
          (rounds < delays.size) ? app.addTimeout(20, &step) : app.addTimeout(300) { app.stop }
        end
      end
      app.addTimeout(0, &step)
      app.run

      assert_equal delays.size, rounds
      assert_equal 0, mdi.numChildren
      assert_equal threads, Thread.list.size, "render threads must be finished"
    end
  end
end
