module Board
  # A teaching-board video's storyboard: plans the board (Ai::BoardPlanner, paid), keeps each scene's
  # part in plan["board"], and gives every scene a still of its finished board as its picture
  # (SceneImage provider "board"), which the render turns into the animated clip (RenderVideoJob).
  class Storyboard
    def initialize(project, planner: Ai::BoardPlanner.new)
      @project = project
      @planner = planner
    end

    def plan!
      scenes = @project.scenes.order(:position).to_a
      result = @planner.call(topic: @project.prompt, scenes: scenes)
      @project.api_usages.create!(provider: Ai::ResearchGenerator::PROVIDER, operation: "board_plan",
                                  units: result.total_tokens, cost_usd: result.cost_usd)
      scenes.each do |scene|
        scene.update!(plan: scene.plan.to_h.merge("board" => result.scenes.fetch(scene.position).to_h))
      end
      draw!
    end

    # The stills, made again from the stored plans (free).
    def draw!
      scenes = @project.scenes.order(:position).includes(:images).to_a
      animator = Animator.new(self.class.layout(@project, scenes))
      Dir.mktmpdir("board-#{@project.id}") do |dir|
        scenes.each_with_index do |scene, index|
          path = animator.still(index, File.join(dir, "scene-#{index + 1}.png"))
          attach(scene, path)
        end
      end
    end

    # The board for these scenes, in the project's frame.
    def self.layout(project, scenes)
      Layout.new(scenes.map { |scene| Plan.scene(scene.plan.to_h["board"]) }, **project.frame_size)
    end

    private
      # The scene's board still: its board picture is drawn again in place and picked, unless the user
      # picked another picture for the scene.
      def attach(scene, path)
        image = scene.images.find(&:board?) || scene.images.build(provider: SceneImage::BOARD_PROVIDER, media_type: "image",
                                                                   credit: "Teaching board", license: "Drawn by Scenivora")
        image.file.attach(io: File.open(path, "rb"), filename: "board-scene-#{scene.position}.png", content_type: "image/png")
        image.save!
        image.select! if scene.selected_image.nil? || scene.selected_image == image
        scene.update!(media_check: nil, media_note: nil) if scene.selected_image == image
      end
  end
end
