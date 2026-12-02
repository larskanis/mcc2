module Mcc2
  module FxHelpers
    include Fox

    def variable_insertion_button_clicked(menubutton, textfield)
      if (dm = @layout.dataman)
        menupane = menubutton.menu
        menupane.each_child { |ch| menupane.removeChild(ch) }
        [dm.data_headers, dm.meta_headers].each_with_index do |headers, idx|
          FXMenuSeparator.new(menupane) if idx > 0
          headers.each do |col|
            FXMenuCommand.new(menupane, col).connect(SEL_COMMAND) do
              text = textfield.text
              text.bytesplice(textfield.cursorPos, 0, "{#{col}[0,999]}")
              textfield.setText(text, true)
            end
          end
        end
        menupane.create
        menupane.resize(menupane.getDefaultWidth, menupane.getDefaultHeight)
        menubutton.handle(menubutton, Fox.FXSEL(Fox::SEL_COMMAND, Fox::FXMenuButton::ID_POST), nil)
      end
    end
  end
end
