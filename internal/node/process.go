package node

import "errors"

var errEmptyCommand = errors.New("command is empty")

// ProcessSpec describes a process started under a PTY/ConPTY by a node.
type ProcessSpec struct {
	Argv       []string
	Cwd        string
	Env        []string
	Cols       int
	Rows       int
	OutputType string
	AgentID    string
}

// AgentSpec is one configurable agent adapter exposed by a node.
type AgentSpec struct {
	ID      string   `json:"id"`
	Name    string   `json:"name"`
	Kind    string   `json:"kind,omitempty"`
	Command []string `json:"command"`
	Cwd     string   `json:"cwd,omitempty"`
}
