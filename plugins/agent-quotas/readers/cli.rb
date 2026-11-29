require 'json'
require 'open3'
require 'timeout'
require 'time'

# Only quota data crosses the plugin process boundary.
def exchange(program, arguments)
  Open3.popen2(program, *arguments, chdir: '/', err: File::NULL) do |input, output, child|
    begin
      Timeout.timeout(25) { yield input, output }
    ensure
      input.close
      unless child.join(0.5)
        Process.kill('TERM', child.pid) rescue nil
        Process.kill('KILL', child.pid) rescue nil unless child.join(1)
      end
    end
  end
end

def receive(output)
  output.each_line do |line|
    message = JSON.parse(line)
    return message if yield message
  end
  raise IOError, 'CLI closed'
end
