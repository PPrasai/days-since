# The public board: the HTML page at / and the same facts as JSON at /incidents.json (CON-days-since-003 section 1,
# AS section 3). The controller is thin: it builds one Board::Summary and renders it. It reads and never writes.
#
# It is an ActionController::Base and not an ApplicationController, on purpose. ApplicationController refuses old
# browsers (allow_browser), and a public page that anyone should open from a phone must not answer 406. /admin keeps
# that gate. The board has no JavaScript, no form and no session, so it sets no cookie.
class BoardController < ActionController::Base
  layout "board"

  # The board's own policy: nothing is allowed but its own stylesheet, its icons and data: images. It applies to
  # this controller only, so /admin, /up and Rails' error pages are untouched.
  content_security_policy do |policy|
    policy.default_src :none
    policy.style_src :self
    policy.img_src :self, :data
    policy.font_src :self
    policy.base_uri :none
    policy.form_action :none
    policy.frame_ancestors :none
  end

  before_action :revalidate_every_time

  def show
    @summary = Board::Summary.build
  end

  def incidents
    render json: Board::Summary.build.to_h
  end

  private

  # Cache-Control: max-age=0, public, must-revalidate. A reader or a CDN may keep the page but must ask again
  # each time; Rails' ETag then answers 304 when nothing changed.
  def revalidate_every_time
    expires_in 0, public: true, must_revalidate: true
  end
end
