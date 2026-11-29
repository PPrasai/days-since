# app/controllers and app/helpers

Controllers receive a request and decide what to answer. See the [Rails chapter](../02-rails.md).

### src/app/controllers/application_controller.rb
<!-- sha: 2dbc62a95237 -->

The parent of every controller we write. It asks Rails to refuse very old browsers (`allow_browser versions: :modern`) and to refresh cached pages when the importmap changes. Shared controller code will go here later.

### src/app/controllers/board_controller.rb
<!-- sha: 65b304aeac48 -->

The controller for the public page at `/`. Its name is `Board` because in Slice 5 this page becomes the safety board. A controller is a class; each public method is an *action* that answers one kind of request. See [controllers](../02-rails.md#controllers).

```ruby
class BoardController < ApplicationController
  def show
  end
end
```

`class BoardController < ApplicationController` makes a new class that inherits from `ApplicationController`. The `show` action is empty on purpose. When an action does not render anything itself, Rails renders the template with the same name, here `app/views/board/show.html.erb`. That is "convention over configuration".

### src/app/helpers/application_helper.rb
<!-- sha: f77fac5ea412 -->

An empty module for view helper methods that every template can use. Nothing in it yet.

