# Walks the model and produces one record per measured object.
module ModelBOQ
  class Takeoff
    attr_reader :records, :skipped_hidden

    def initialize(model, options = {})
      @model = model
      @visible_only = options.fetch(:visible_only, true)
      @selection = options[:selection]
      @overrides = options[:overrides] || {}
      @cache = {}
      @records = []
      @skipped_hidden = 0
    end

    def run
      if @selection && !@selection.empty?
        # Inside an open group the API already reports model coordinates.
        base = Geom::Transformation.new
        walk_children(@selection.to_a, base, nil, nil, nil, 'Selection')
        loose = @selection.grep(Sketchup::Face)
        add_shells(Measure.shells(loose), base, nil, nil, nil, 'Loose geometry', 'Untagged', nil) unless loose.empty?
      else
        walk(@model.entities, Geom::Transformation.new, nil, nil, nil, 'Loose geometry', 'Untagged')
      end
      self
    end

    private

    def visible?(e)
      return true unless @visible_only
      ok = e.visible? && e.layer.visible?
      @skipped_hidden += 1 unless ok
      ok
    end

    def walk(entities, tr, ctx, material, root, name, tag)
      shells = (@cache[entities.parent] ||= Measure.shells(entities))
      add_shells(shells, tr, ctx, material, root, name, tag, root)
      walk_children(entities, tr, ctx, material, root, tag)
    end

    def walk_children(entities, tr, ctx, material, root, parent_tag)
      entities.each do |e|
        next unless e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
        next unless visible?(e)
        defn = e.definition
        name = e.name.to_s.empty? ? defn.name.to_s : e.name.to_s
        tag = e.layer.name == 'Layer0' || e.layer.name == 'Untagged' ? parent_tag : e.layer.name
        mat = e.material ? e.material.display_name : material
        own = classify(e, defn, tag)
        child_ctx = own || ctx
        full = tr * e.transformation
        base = clean(name)
        key = make_key(tag, base, mat)
        forced = @overrides[key]
        type = forced || (child_ctx && child_ctx[0])
        if Classify::ASSEMBLY.include?(type)
          add_assembly(e, defn, full, forced ? [forced, 'You'] : child_ctx, mat, root || e, base, tag, key)
        else
          walk(defn.entities, full, forced ? [forced, 'You'] : child_ctx, mat, root || e, base, tag)
        end
      end
    end

    def classify(e, defn, tag)
      if (t = Classify.ifc_type(defn)) then return [t, 'IFC type'] end
      if (t = Classify.by_text(e.name)) then return [t, 'Name'] end
      if (t = Classify.by_text(defn.name)) then return [t, 'Name'] end
      if (t = Classify.by_text(e.layer.name)) then return [t, 'Tag'] end
      nil
    end

    # "Wall#12", "Wall 3" and "Wall" are the same thing on a bill.
    def clean(name)
      n = name.to_s.sub(/#\d+\z/, '').sub(/[\s_\-]+\d+\z/, '').strip
      n.empty? ? 'Unnamed' : n
    end

    def make_key(tag, name, mat)
      [tag, name, mat || '-'].join(' | ')
    end

    def add_shells(shells, tr, ctx, material, _unused, name, tag, root)
      shells.each do |sh|
        q = Measure.quantities(sh, tr)
        next if q[:total] <= 0
        mats = {}
        q[:mats].each do |m, a|
          slot = (mats[m || material] ||= { :top => 0.0, :bottom => 0.0, :vert => 0.0 })
          a.each { |k, v| slot[k] += v }
        end
        q[:mats] = mats
        main_mat = mats.max_by { |_, a| a.values.inject(:+) }[0]
        key = make_key(tag, name, material || main_mat)
        forced = @overrides[key]
        type, source = forced ? [forced, 'You'] : Classify.resolve(ctx, main_mat, q)
        @records << q.merge(:key => key, :name => name, :tag => tag, :material => main_mat,
                            :type => type, :source => source, :entity => root, :count => 1)
      end
    end

    def add_assembly(_inst, defn, tr, ctx, mat, root, name, tag, key)
      bb = defn.bounds
      lo = [bb.min.x.to_f, bb.min.y.to_f, bb.min.z.to_f]
      hi = [bb.max.x.to_f, bb.max.y.to_f, bb.max.z.to_f]
      w, d, h = Measure.box_dims(lo, hi, tr)
      wide = [w, d].max
      # Lying flat in its own axes: use the two largest sizes.
      sizes = [w, d, h].sort
      wide, h = sizes[2], sizes[1] if h < 0.3 && sizes[1] > 0.3
      @records << { :solid => true, :why => nil, :volume => 0.0, :total => 0.0, :top => 0.0, :bottom => 0.0, :vert => 0.0,
                    :face => wide * h, :plan => w * d, :main => wide * h, :mats => {}, :lo => nil, :hi => nil,
                    :dims => [wide, [w, d].min, h], :key => key, :name => name, :tag => tag, :material => mat,
                    :type => ctx[0], :source => ctx[1], :entity => root, :count => 1, :assembly => true }
    end
  end
end
