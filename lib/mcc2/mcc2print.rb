#!/usr/bin/env ruby

require "mcc2"
require "fileutils"
require "tempfile"
require "optparse"
require "i18n"
require "ruby-zint"

module Mcc2
  # the main class of the program
  class Mcc2Print
    attr_accessor :verbose

    def initialize
      @xpath_changes = {}
    end

    def start!(layout_fname, xpath_changes = {})
      lf = Mcc2::LayoutFile.load_from_xml(layout_fname, @xpath_changes.merge(xpath_changes))
      lf.warnings.each { |warning| $stderr.puts warning }
      printer = lf.build_printer_instance
      dataman = lf.build_dataman_instance
      rows = dataman.rows || [nil]

      rows.each do |row|
        printer.print_card(lf, row)
      end
      printer.close
    end

    def add_xpath_value(param)
      xpath, value = param.split("~", 2)
      @xpath_changes[xpath] = value
    end

    def self.run(argv)
      Thread.abort_on_exception = true

      app = new

      OptionParser.new do |opts|
        opts.banner = "Usage: #{$0} <layout.mcc2>* [options]"

        opts.on("-v", "--[no-]verbose", "Run verbosely", &app.method(:verbose=))
        Locales.add_lang_option(opts)
        opts.on("-x", "--xpath-value XPATH~VALUE", "Replace XML-value on the given xpath", &app.method(:add_xpath_value))
        opts.separator "\tExamples:"
        opts.separator "\t -x //Layout/datasource~mydata.csv"
        opts.separator "\t -x {layout.mcc2}//Layout/fileprinter_save_as~image_%d_%p.png"
      end.parse!

      app.start!(argv[0])
    end
  end
end
