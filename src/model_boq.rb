# Model BOQ - quantity take-off and costed BOQ for SketchUp.
require 'sketchup.rb'
require 'extensions.rb'

module ModelBOQ
  VERSION = '1.0.0'.freeze unless defined?(VERSION)
  unless defined?(@registered)
    ext = SketchupExtension.new('Model BOQ', File.join(File.dirname(__FILE__), 'model_boq', 'main'))
    ext.version = VERSION
    ext.description = 'Measures any SketchUp model and produces a costed bill of quantities with location-based rates.'
    Sketchup.register_extension(ext, true)
    @registered = true
  end
end
